# Direct-Attack Chase Along the Navmesh (2026-10-25)

**Status:** Applied in `a09fa88` (`pathfinding_tweaks`). The "Optional extension" below turned out to be needed and is in `auto_engage_lost_target_and_walls.md` (2026-11-08).
**Phase:** Phase 6, command/input polish.
**Relates to:** `src/units/Unit.gd` (`move_to_target()`, `move_along_path()`), `src/units/UnitStateMachine.gd` (`ENGAGING`), `notes/notes_multiplayer.md` Issue 3 (determinism).

---

## The problem

`ENGAGING`'s `_state_logic()` calls `parent.move_to_target(target.position)` every tick. `move_to_target()` steers **straight at the target**, with melee sidestepping and ray avoidance. It never touches `NavigationAgent2D`.

That was fine while every engagement started from auto-acquire. `vision.possible_targets` only holds units within `vision_range` (100 px for Lizardkin and Deathknight), so the chase is always short and usually in the open.

A direct `ATTACK` order has no such limit. Right-click an enemy across the map, or on the far side of a wall, and units walk straight at it and grind against the first wall in the way. The sidestep logic makes them shuffle along it, but it can't route around anything bigger than a unit.

## Design

Path-follow while far, steer straight when close:
- **Far** (more than `CHASE_DIRECT_DISTANCE` beyond `attack_range`): follow a navmesh path to the target's position, re-pathing as the target moves.
- **Close:** keep using `move_to_target()` exactly as today. Its sidestep logic is what spreads melee units around a target, and a navmesh path adds nothing over a few dozen pixels.

### Why not reuse `move_along_path()`

`move_along_path()` belongs to move commands. Besides stepping along the path, it calls:
- `_check_for_colliders_reaching_target()`: compares against `movement_target` and `movement_group`, and can start `StopTimer`, whose timeout sets `active_command_type = NONE` and idles the unit.
- `_check_for_movement_progress()`: runs in `ENGAGING` too, and starts `MovementCommandTimer`. That timer's timeout measures progress against `movement_target`, which during a chase is still the *previous* move command's destination. It can decide the unit is stuck and idle it with `active_command_type = NONE`, silently cancelling the attack.

**Update (2026-11-02):** Review 2's Bug C now stops both timers in `_enter_state()` whenever a unit enters `ENGAGING`. That stop only happens once, on entry. `_check_for_movement_progress()` (`Unit.gd:203-208`) still restarts `MovementCommandTimer` on any tick where it runs in `ENGAGING`, so calling `move_along_path()` from the chase would bring the problem back. The reasoning above still holds.

**Precedent:** Follow (`right_click_review_2_and_follow.md`) does use `move_along_path()`. It works because it runs in `MOVING`, owns `movement_target` (it re-paths with `set_movement_target()`), and guards both timer callbacks so they only pause a follow and never end it. A direct attack runs in `ENGAGING` and must not overwrite `movement_target`, so it can't copy that approach as-is.

So the chase gets its own small stepping function that only shares `navigation_agent` and `_move_with_avoidance()`. It never touches `movement_target`, `movement_group`, or either timer.

### `Unit.gd`

```gdscript
# --- Direct-attack chase ---
# Beyond attack_range + this, chase along the navmesh instead of steering straight.
const CHASE_DIRECT_DISTANCE := 96.0
# Re-path at most this often...
const CHASE_REPATH_INTERVAL := 0.25
# ...and only if the target has moved at least this far since the last path.
const CHASE_REPATH_DISTANCE := 16.0

var _chase_repath_cooldown := 0.0
var _chase_repath_phase := 0.0
var _chase_path_target := Vector2.INF

# Called when a direct attack starts, so the first tick paths immediately
# instead of following whatever the last move command left in the agent.
func reset_chase() -> void:
	_chase_path_target = Vector2.INF
	# Deterministic stagger (NOT randf(), see notes_multiplayer.md Issue 3): spreads
	# a big group's re-path queries over ticks, identically on every peer.
	_chase_repath_cooldown = 0.0
	_chase_repath_phase = float(hash(String(name)) % 1000) / 1000.0 * CHASE_REPATH_INTERVAL

func chase_target(target_position: Vector2) -> void:
	if position.distance_to(target_position) <= attack_range + CHASE_DIRECT_DISTANCE:
		move_to_target(target_position)
		return
	_chase_repath_cooldown -= get_physics_process_delta_time()
	if _chase_path_target == Vector2.INF or (_chase_repath_cooldown <= 0.0
			and _chase_path_target.distance_to(target_position) > CHASE_REPATH_DISTANCE):
		_chase_repath_cooldown = CHASE_REPATH_INTERVAL + _chase_repath_phase
		_chase_repath_phase = 0.0
		_chase_path_target = target_position
		navigation_agent.target_position = target_position
	if navigation_agent.is_navigation_finished():
		move_to_target(target_position)
		return
	velocity = position.direction_to(navigation_agent.get_next_path_position()) * movement_speed
	_move_with_avoidance()
```

The first path is requested immediately, so a fresh order reacts at once. The phase offset only delays the *second* re-path, which spreads later re-paths out over different ticks.

### `UnitStateMachine.gd`

1. In `_execute_command()`'s `ATTACK` case (the fixed version from `right_click_attack_target.md` Bug 3), call `parent.reset_chase()` right after `parent.targeting.set_target(target)`.
2. In `_state_logic()`'s `ENGAGING`, choose the movement by command:

```gdscript
		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				if active_command_type == Commands.ATTACK:
					parent.chase_target(target.position)
				else:
					parent.move_to_target(target.position)
			else:
				_set_state(State.IDLE)
```

Opportunistic engagements (idle, attack-move, patrol, hold) stay exactly as they are. Their targets come from `vision.possible_targets`, so they're always within `vision_range`.

**Correction (2026-11-08):** being within `vision_range` doesn't mean being reachable in a straight line. Testing showed a neutral Lizardkin stuck behind stone walls while chasing an auto-acquired Scout. `auto_engage_lost_target_and_walls.md` switches all of ENGAGING to `chase_target()` and moves `reset_chase()` into `_enter_state()`.

### After the chase

When the attack ends (see the IDLE completion point, Bug 2), the next command sets `navigation_agent.target_position` itself (`set_movement_target()`). With an empty queue the unit idles. IDLE's `ATTACK_MOVE`/`PATROL` branch calls `recalculate_path()`, which re-aims the agent at `movement_target`, so leftover chase state doesn't leak into later movement.

---

## Cost

- Every re-path is a NavigationServer path query. In the worst case, 100 units right-clicked onto one far-away moving target means up to 400 queries/s. In practice it's less, because a query only happens if the target moved more than 16 px.
- That load only exists while a far-away direct attack is active. Once a unit is within `attack_range + 96`, it stops querying.
- Profile with the stress-test map (`completed/2026-10-03_stress-test-profiling/`): select a big blob, right-click a single far-away enemy that keeps moving, and watch the Navigation monitor. If it's a problem, raise `CHASE_REPATH_INTERVAL`, or have one unit per group path and the rest follow it (flow-field style). That's out of scope here.

## Determinism

The NavigationServer gives the same path for the same map and inputs, so the chase is deterministic as long as positions agree. The stagger uses a hash of the node name, which is identical on every peer, instead of `randf()` or `get_instance_id()`, which differ per peer. This is the same rule as `notes_multiplayer.md` Issue 3.

## Optional extension

**Update (2026-11-08): needed now, applied in `auto_engage_lost_target_and_walls.md`.** Walls inside the existing 100 px vision range were already enough to cause it.

If melee units get bigger vision ranges later (or ranged units arrive), auto-acquired targets can also end up across walls. Using `chase_target()` for all `ENGAGING` would then be a one-line change: drop the `Commands.ATTACK` check in `_state_logic()`.

---

## Testing checklist

- Right-click an enemy on the far side of a wall → units path around the wall, then switch to direct steering for the last ~100 px.
- Right-click a far enemy that's moving → units keep re-pathing toward it and don't path to where it *was*.
- Right-click an enemy that's only a short distance away → no visible change from today (direct steering and sidestepping).
- Issue a move, then right-click a far enemy before arriving, and let it chase for several seconds → the attack isn't cancelled by `StopTimer`/`MovementCommandTimer`. (Bug C already covers the timer still running from the earlier move. The several-second chase is what checks that `chase_target()` never restarts a timer itself.)
- Chase ends (target dies) with nothing queued → the unit idles in place and doesn't wander back to an old move destination.
- Stress test: 100+ units right-click one far-away enemy → no physics-frame spikes from navigation queries.
