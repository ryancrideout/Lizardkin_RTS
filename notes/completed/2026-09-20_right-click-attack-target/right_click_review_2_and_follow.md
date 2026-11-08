# Right-Click Attack: Second Review + Follow Command (2026-11-01)

**Status (2026-11-02): all applied and merged to `main` (PR #79).** Bugs A-E and Follow are in the code, and right-click attack and Follow work in play-testing (`491b853`). What's still open: the remaining "Minor cleanup" item, the `active_commander` load risk (see the SaveLoadManager section), and the re-test items below that haven't been run yet.
**Original status:** Review of commit `a63dcfc` ("Applied bug fixes") on `right_click_attack`. Play-testing showed attack-move onto a unit works, but a plain right-click on an enemy does not attack. This doc has the root cause, the other bugs found in this pass, and a design for the StarCraft-style **Follow** command (right-click on an own or allied unit).
**Relates to:** `src/player/Player.gd`, `src/globals/Command.gd`, `src/units/UnitStateMachine.gd`, `src/units/Unit.gd`, `src/globals/SaveLoadManager.gd`.
**Parent doc:** `right_click_attack_target.md` (Bugs 1-7 and the attack-move proposal there are applied).

**Update (2026-11-01, commit `d29de81`):** Bug A, Bug B, Bug C, and Follow are applied, and Follow works in play-testing. Right-click on an enemy still didn't attack. That was **my design error (Bug D below), not a transcription mistake.** The review also found one small transcription slip (Bug E).

**Update (2026-11-01, commit `491b853`):** Bug D and Bug E are applied. Right-click on an enemy now attacks.

---

## Bug D: right-click on an enemy turns into a MOVE when the enemy has no owner (design error in this doc) — FIXED in `491b853`

**Symptoms seen in play-testing (both have this one cause):**
1. Right-click an enemy: no red flash, and the units just walk over to it.
2. The "Attack walks to the click spot first" quirk: units ignore the target even once it's in range and walking into them. They only fight after reaching the spot that was clicked. That's because the order **was a `MOVE`** to the click point. On arrival the unit goes `IDLE` + `NONE`, and normal auto-acquire then picks the enemy. A real `ATTACK` checks `target_within_range()` every tick while `ENGAGING`, so it would swing as soon as the target came into range.

**Cause:** single-player only registers one player. `MapSetup._on_start_button_pressed()` adds only `GameManager.Players[0]`. The test map's enemy Lizardkin have `player_id = 1`, so `BaseMap.set_unit_owner()` finds no player for them and leaves `unit_owner == null`. The `_build_click_command()` I wrote treats them like this:
- `is_enemy = unit_owner != null and unit_owner.team != team` gives `false`
- `if target_unit.unit_owner != null:` (Follow) also fails
- so it falls through to `MOVE`, with no flash

Attack-move worked because it doesn't look at owners. Follow worked because your own units do have an owner.

The rest of the game already treats "no owner" as hostile:
- `VisionComponent` adds anything whose `unit_owner != unit.unit_owner` to `possible_targets`.
- `FogOfWar` only reveals units whose `unit_owner.team == local_team`.
- `deal_damage()`'s bounty guard has its own `unit_owner == null` case.

The click builder should agree. **Fix (`Player._build_click_command()`):** only units on your own team are friendly, so anything else gets attacked, and Follow becomes the plain `else`:

```gdscript
func _build_click_command(command_type: Command.Type, world_position: Vector2, can_target_units: bool) -> Command:
	var timestamp := Time.get_ticks_msec()
	if can_target_units and (command_type == Command.Type.ATTACK_MOVE or command_type == Command.Type.NONE):
		var target_unit := _query_unit_at_point(world_position)
		if target_unit != null:
			# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
			# about command authority. Ownerless units (e.g. a test map's units for a
			# player slot nobody filled) count as enemies, matching VisionComponent.
			var is_enemy: bool = target_unit.unit_owner == null or target_unit.unit_owner.team != team
			if command_type == Command.Type.ATTACK_MOVE or is_enemy:
				target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
				return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
			target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
			return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)
```

Also update the `Right-click | Empty ground, or an ownerless unit | MOVE` row in the Follow table below. Ownerless units are now attacked.

**Side note on the test setup:** in a real skirmish against a second player or AI, enemies have an owner and the old code would have worked. The bug only shows up in single-player test maps with units for an unfilled slot. The fix is still right, because ownerless units shouldn't be followable or invisible to right-click.

## Bug E: the stuck-timer guard was transcribed as `if`, not `elif` (`UnitStateMachine.gd:287`) — FIXED in `491b853`

In `_on_MovementCommandTimer_timeout()`, the line after the `FOLLOW` block reads `if command_queue.size() != 0:`. It should be `elif`. As written, a stuck follower first pauses correctly, and then:
- with an empty queue, it falls into the `else` and sets `active_command_type = Commands.NONE`, which ends the follow;
- with a shift queue, it emits `command_completed` and skips to the next command.

You'd see this when followers jam behind each other in a tight spot. They stop following for good instead of starting again. Fix:

```gdscript
				if active_command_type == Commands.FOLLOW:
					# Stuck while following: pause, but keep following.
					_set_state(State.IDLE)
					parent.movement_target = parent.position
				# If the array isn't empty, we're working with a shift command and want to move
				# onto the next command.
				elif command_queue.size() != 0:
					command_completed.emit()
```

## Rest of the `d29de81` check

Matches the doc: the right-click branch, the minimap `false, false` arguments, the `_enter_state()` timer stops, the `FOLLOW` enum/constants/`_execute_command()`/IDLE/MOVING branches, `_get_follow_target()`, and the `_on_StopTimer_timeout()` guard. Your `ATTACK` case also dropped the redundant `is_instance_valid()`, which is fine.

**Re-test after D and E:**
- Right-click an enemy Lizardkin on the single-player test map → red flash, chase, and it swings **as soon as** the target is in range, including when the target walks into it before the attacker reaches the click spot.
- Right-click your own unit → still a green flash and Follow.
- Jam two or three followers through a narrow gap → they keep following once they're through (Bug E).

---

## Bug A: right-click on an enemy never makes a real attack (root cause of the play-test bug) — FIXED in `d29de81`

`Player._queue_command_at_world_position()`, `MOUSE_BUTTON_RIGHT` branch (`Player.gd:374-398`). The old pre-query block was kept when `_build_click_command()` was added, and the two now conflict:

1. The old block hit-tests, finds the enemy, flashes it, and calls `_set_pending_command_type(Command.Type.ATTACK)`.
2. It then calls `_build_click_command(pending_command_type, ...)`, which is now `ATTACK`, not `NONE`.
3. `_build_click_command()` only hit-tests for `ATTACK_MOVE` or `NONE`. For `ATTACK` it falls through to `Command.new(ATTACK, world_position, timestamp)` **with an empty `target_path`**.

What each unit does with that command (`UnitStateMachine._execute_command()`):
- **Scout** (`can_attack = false`): takes the unarmed fallback, a `MOVE` to the click point. It walks to the enemy.
- **Lizardkin/Deathknight:** `get_node_or_null(NodePath())` returns `null`, so the "target gone" branch runs: `IDLE` with `ATTACK`. The next tick completes it (`NONE`), and IDLE's normal auto-acquire (`best_enemy_target()`) picks whatever enemy is in vision. The unit walks over and fights, but it's not locked on. It retargets like any idle unit and never goes after units outside its vision.

Attack-move worked because the left-click branch passes `ATTACK_MOVE` straight into `_build_click_command()`.

**Fix:** delete the old block. `_build_click_command()` already handles `NONE`. Replace the whole right-click branch with:

```gdscript
		MOUSE_BUTTON_RIGHT:
			command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			# Reset pending command type for future commands
			_set_pending_command_type(Command.Type.NONE)
```

This also removes the double hit-test, and stops `ATTACK` from being armed on the command card (old Bug 6, which came back with the leftover block). Also delete the commented-out `# command_issued = Command.new(...)` line in the left-click branch.

## Bug B: minimap clicks still lock onto units — FIXED in `d29de81`

`_build_click_command()`'s comment says minimap clicks pass `can_target_units = false`, but `_on_minimap_left_clicked()`/`_on_minimap_right_clicked()` (`Player.gd:284-293`) don't pass it, so it defaults to `true`. An attack-move or right-click on the minimap hit-tests the world at that point and can lock onto one unit (or, with Follow, start following one). Fix:

```gdscript
func _on_minimap_left_clicked(world_position: Vector2) -> void:
	if pending_command_type != Command.Type.NONE:
		_queue_command_at_world_position(world_position, MOUSE_BUTTON_LEFT, false, false)
	else:
		camera.position = world_position
		camera.reset_smoothing()
		camera._fix_out_of_bounds_camera()

func _on_minimap_right_clicked(world_position: Vector2) -> void:
	_queue_command_at_world_position(world_position, MOUSE_BUTTON_RIGHT, false, false)
```

## Bug C: timers from the previous command can cancel a new attack (blocks "override mid-command") — FIXED in `d29de81`

This matters for your requirement that a right-click on a unit always overrides the current command. Overriding already works structurally: a non-shift `process_command()` clears the queue and calls `_execute_command()`, which clears the target. But two timers from the old move survive:

- **`MovementCommandTimer`** is started by `move_along_path()` while `MOVING`, and `_enter_state()` only stops it for `IDLE`/`ATTACKING`/`DYING`. Right-click an enemy mid-move → `ENGAGING` with the timer still running. When it fires, it measures progress toward the **old** `movement_target`. The unit is chasing something else, so it often looks "stuck". With an empty queue it goes `IDLE` + `NONE`, which drops the attack, and the unit auto-acquires whatever is nearest. With a shift queue it emits `command_completed` and skips to the next queued command.
- **`StopTimer`** is started near the destination when bumping into an arrived group member. Only `set_movement_target()` stops it, and `ATTACK` never calls that. If it's running when you right-click, its timeout sets `IDLE` + `NONE` the same way.

The same leak exists for attack-move today (`MOVING` → `ENGAGING` keeps the movement timer, and the attack-move destination can be dropped mid-fight). There's also an old edge case: arrive, then press Hold while the stop timer is still running, and the timeout cancels the Hold.

**Fix (`UnitStateMachine._enter_state()`):** neither timer means anything outside `MOVING`, so stop both on every other state:

```gdscript
	match new_state:
		State.IDLE, State.ENGAGING, State.ATTACKING, State.DYING:
			# Both timers only track progress along a move path. Stop them as soon as
			# we're doing anything else, so a leftover timeout from an earlier move
			# can't cancel the command that replaced it.
			parent.movement_command_timer.stop()
			parent.stop_timer.stop()
```

(`stop_timer` is already exposed on `Unit` as `@onready var stop_timer = $StopTimer`.)

## Minor cleanup

- ~~`UnitStateMachine.gd:173-175` and `:192-194`: delete the commented-out `#if active_command_type == Commands.ATTACK:` blocks. The IDLE completion point replaced them.~~ Done.
- ~~`UnitStateMachine.gd:79`: `is_instance_valid(target)` is redundant after `get_node_or_null()`. Harmless; drop it if you like.~~ Done.
- ~~`Player.gd:375, 385, 390`: commented-out `target_path` lines go away with the Bug A fix.~~ Done.
- **Still open:** the commented-out `# command_issued = Command.new(pending_command_type, ...)` line in the left-click branch of `_queue_command_at_world_position()` (`Player.gd:364`). `_build_click_command()` replaced it on the next line.

---

## Feature: Follow (right-click on an own or allied unit)

### Behaviour (StarCraft rules)

| Input | Lands on | Result |
|---|---|---|
| Right-click, nothing armed | Enemy unit | `ATTACK` it, red flash (Bug A fix) |
| Right-click, nothing armed | Own or allied unit | **`FOLLOW` it, green flash (new)** |
| Right-click, nothing armed | Empty ground | `MOVE` (ownerless units are attacked, see Bug D) |
| Attack-move | Any unit | `ATTACK` it (unchanged) |
| Move / Patrol armed, or any minimap click | Anything | Hitboxes ignored (unchanged) |

- **Follow never ends on its own.** The follower paths to the target and stops close to it. When the target moves again, the follower starts again. It only ends when the target dies or is freed, or when a new command overrides it. A shift-queued Follow therefore blocks the commands queued after it, just like in StarCraft.
- **Followers don't fight**, like a Move. Neither the `MOVING` nor the `IDLE` branch for `FOLLOW` auto-acquires enemies. Override with a right-click or attack-move to make them fight.
- **Self-follow:** right-click one of your own selected units → the others follow it, and it ignores the order (same `target != parent` guard as `ATTACK`).
- **Pathing:** unlike the `ENGAGING` chase, Follow uses the navmesh (`move_along_path()`) and re-paths when the target has moved `FOLLOW_REPATH_DISTANCE` from the last path goal. Re-pathing every tick would be wasteful.
- **Hysteresis:** stop within `FOLLOW_STOP_DISTANCE`, restart beyond `FOLLOW_RESUME_DISTANCE`. Two thresholds keep the follower from twitching every time the target shuffles a pixel.
- **Override:** a non-shift right-click on any unit, allied or enemy, replaces whatever the unit is doing. The existing `process_command()` handles that. Bug C is what makes it reliable.
- **No `TargetingComponent`:** the follow target is read from `active_command.target_path` each tick, not stored with `targeting.set_target()`. That keeps it out of `attackers_count` (melee crowding), and save/load needs no new state (see below).

### `Command.gd`

Append (never insert) `FOLLOW`. `active_command_type` is saved as a raw int. Add a helper so save/load doesn't have to list every unit-targeted type:

```gdscript
enum Type {
	NONE,
	MOVE,
	ATTACK_MOVE,
	PATROL,
	HOLD,
	STOP,
	ATTACK,
	FOLLOW
}

# ...existing vars, _init, to_dict, from_dict unchanged...

# Commands whose target_path points at a unit (needs save/load remapping).
static func targets_unit(command_type: int) -> bool:
	return command_type == Type.ATTACK or command_type == Type.FOLLOW
```

(Keep the enum's existing first entries as they are in your file. Only the trailing `FOLLOW` is new.)

### `Unit.gd`: generalise the flash

Replace `TARGET_FLASH_COLOR` and `flash_attack_target()` with:

```gdscript
const ATTACK_FLASH_COLOR := Color(1, 0, 0, 1)
const FOLLOW_FLASH_COLOR := Color(0, 1, 0, 1)
# Was 0.3 in this proposal. Raised to 1.0 on purpose during play-testing and still being tuned.
const TARGET_FLASH_DURATION := 1.0

var _target_flash_tween: Tween = null
```

```gdscript
func flash_command_target(color: Color) -> void:
	if _target_flash_tween and _target_flash_tween.is_valid():
		_target_flash_tween.kill()
	$Selected.modulate = color
	$Selected.visible = true
	_target_flash_tween = create_tween()
	_target_flash_tween.tween_interval(TARGET_FLASH_DURATION)
	_target_flash_tween.tween_callback(func():
		$Selected.modulate = Color.WHITE
		$Selected.visible = selected
	)
```

### `Player.gd`: `_build_click_command()`

> **Superseded by Bug D.** This is the version from the original proposal, kept for reference. It treats ownerless units as neither enemy nor followable, which turned right-clicks on them into a plain `MOVE`. **Do not copy this one.** The code on `main` (`Player.gd:417-433`) is the Bug D version at the top of this doc.

```gdscript
# Builds the command for a click. Like StarCraft, a click that lands on a unit's
# hitbox can target that unit:
# - Attack-move: ATTACK any unit, including your own.
# - Default right-click (nothing armed): ATTACK an enemy, FOLLOW an own/allied
#   unit, otherwise it's a plain move.
# Move/Patrol ignore hitboxes. Minimap clicks pass can_target_units = false, since
# a minimap pixel covers too much ground to mean "that unit".
func _build_click_command(command_type: Command.Type, world_position: Vector2, can_target_units: bool) -> Command:
	var timestamp := Time.get_ticks_msec()
	if can_target_units and (command_type == Command.Type.ATTACK_MOVE or command_type == Command.Type.NONE):
		var target_unit := _query_unit_at_point(world_position)
		if target_unit != null:
			# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
			# about command authority.
			var is_enemy: bool = target_unit.unit_owner != null and target_unit.unit_owner.team != team
			if command_type == Command.Type.ATTACK_MOVE or is_enemy:
				target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
				return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
			if target_unit.unit_owner != null:
				target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
				return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)
```

The `FOLLOW` branch can only be reached with `NONE`, because attack-move always takes the `ATTACK` branch first.

### `UnitStateMachine.gd`

**Enum + constants** (append `FOLLOW`):

```gdscript
enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD,
	PATROL,
	ATTACK,
	FOLLOW
}
var active_command_type: Commands = Commands.NONE
var active_command = null

# Follow: stop once this close to the target, start again once it gets farther
# than RESUME (the gap stops twitching), and re-path once the target has moved
# REPATH away from where our current path leads. Unit radii are ~8 px.
const FOLLOW_STOP_DISTANCE := 24.0
const FOLLOW_RESUME_DISTANCE := 40.0
const FOLLOW_REPATH_DISTANCE := 16.0
```

**`_execute_command()`:** new case after `ATTACK`:

```gdscript
		Command.Type.FOLLOW:
			active_command_type = Commands.FOLLOW
			var follow_target = _get_follow_target()
			if follow_target != null:
				parent.set_movement_target(follow_target.position)
				_set_state(State.MOVING)
			else:
				# Target gone, or ourselves. IDLE completes it next tick.
				_set_state(State.IDLE)
```

**Helper** (anywhere in the file; reads the target fresh each tick, so a saved/loaded follow works without extra state):

```gdscript
# The unit an active FOLLOW is following, or null once it's gone, dying, or us.
func _get_follow_target():
	if active_command == null:
		return null
	var target = parent.get_node_or_null(active_command.get("target_path", NodePath()))
	if target == null or target == parent or target.is_dying():
		return null
	return target
```

**`_get_transition()`, `State.IDLE`'s match:** new case after `Commands.ATTACK`:

```gdscript
				Commands.FOLLOW:
					var follow_target = _get_follow_target()
					if follow_target == null:
						# Target died or was freed. Like ATTACK, this is the one place
						# a follow completes.
						active_command_type = Commands.NONE
						command_completed.emit()
					elif parent.position.distance_to(follow_target.position) > FOLLOW_RESUME_DISTANCE:
						parent.set_movement_target(follow_target.position)
						_set_state(State.MOVING)
```

**`_get_transition()`, `State.MOVING`:** handle `FOLLOW` first and leave the existing logic untouched below it:

```gdscript
		State.MOVING:
			if active_command_type == Commands.FOLLOW:
				var follow_target = _get_follow_target()
				if follow_target == null:
					_set_state(State.IDLE)
				elif parent.position.distance_to(follow_target.position) < FOLLOW_STOP_DISTANCE:
					parent.movement_target = parent.position
					_set_state(State.IDLE)
				elif follow_target.position.distance_to(parent.movement_target) > FOLLOW_REPATH_DISTANCE:
					parent.set_movement_target(follow_target.position)
				return
			var enemy = parent.targeting.best_enemy_target() if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) else null
			# ...rest of MOVING unchanged...
```

The early `return` is needed because the existing arrival check (`distance_to(movement_target) < target_max`) would otherwise complete the follow as soon as the follower reached the spot the target was at.

**Timer guards.** While following, `move_along_path()` runs both movement timers. Their timeouts set `NONE`, which would end the follow when a follower gets jammed behind its friends or bumps into an arrived group member. For `FOLLOW` they should only pause the unit. IDLE's `FOLLOW` case starts it again once the target pulls away:

```gdscript
func _on_StopTimer_timeout():
	# We're going to need more logic to handle shift commands.
	if state != State.DYING:
		_set_state(State.IDLE)
		parent.movement_target = parent.position
		# A follow never ends just because we stopped moving - IDLE restarts it.
		if active_command_type != Commands.FOLLOW:
			active_command_type = Commands.NONE
```

```gdscript
func _on_MovementCommandTimer_timeout() -> void:
	if state != State.DYING:
		if parent.previous_distance_to_target != null:
			var current_distance_to_target = parent.position.distance_to(parent.movement_target)
			if abs(current_distance_to_target - parent.previous_distance_to_target) < parent.movement_threshold:
				if active_command_type == Commands.FOLLOW:
					# Stuck while following: pause, but keep following.
					_set_state(State.IDLE)
					parent.movement_target = parent.position
				# If the array isn't empty, we're working with a shift command and want to move
				# onto the next command.
				elif command_queue.size() != 0:
					command_completed.emit()
				# In this case, array is empty so we DON'T have a shift command, it's regular.
				else:
					_set_state(State.IDLE)
					parent.movement_target = parent.position
					active_command_type = Commands.NONE
			else:
				# Reset the previous position.
				parent.previous_distance_to_target = parent.position.distance_to(parent.movement_target)
```

### `SaveLoadManager.gd`

Both helpers check `== Command.Type.ATTACK`. Switch them to the helper so `FOLLOW`'s `target_path` gets remapped too:

```gdscript
# _prepare_command_dict_for_save()
	if Command.targets_unit(prepared.type):
```

```gdscript
# _resolve_command_target()
	if Command.targets_unit(command_dict.type):
```

An **active** follow at save time works after loading with no other changes. `_resolve_command_target()` rewrites `active_command.target_path` in place, and `_get_follow_target()` reads it every tick.

**Pre-existing risk this will expose (still open as of 2026-11-02):** `Unit.load_data()` sets `active_commander = unit_data.active_commander`, which is the saved **`player_id` int**, not a `Player` node. `set_movement_target()` calls `active_commander.get_movement_group()`. A loaded unit that calls `set_movement_target()` before being reselected (a loaded patrol at its turnaround, and now a loaded follower as soon as its target moves) will hit "Invalid call on int". Worth resolving `active_commander` back to the `Player` node in `load_game()`, or guarding `set_movement_target()`. This is out of scope for this branch, but test it (see the checklist).

### Structures (future)

`_query_unit_at_point()` only returns `Unit`, so right-clicking an own structure does nothing special yet. The design in the parent doc ("Structures (future)") covers it. For Follow, a structure only needs `position`, `is_dying()`, `unit_owner`, `visible` and `flash_command_target()`. Following a structure that never moves is just a Move that ends next to it, which is what StarCraft does.

### Possible follow-up (not proposed now)

StarCraft unarmed units (Overlords, Observers) **follow** an enemy that's right-clicked. Our Scout does a plain `MOVE` to the click point (old Bug 3's fallback). Switching the Scout to `FOLLOW` is a one-line change in `_execute_command()`'s `can_attack` branch. But it would follow units into fog, which is the same problem as `attack_target_lost_in_fog.md`, so solve that first.

---

## Testing checklist

Bug fixes:
- Select Lizardkin, right-click an enemy → red flash, chase, kill. Walk a second enemy past it → it stays on the first target.
- Select the Scout, right-click an enemy → walks to the click point, no attack.
- Right-click an enemy **while the selection is mid-move** → it switches to attacking immediately and keeps chasing past ~1-2 s (Bug C: the old timer used to cancel it here).
- Shift-queue: move, then attack enemy X, then move → the attack isn't skipped partway through the chase.
- Minimap: attack-move and right-click on a minimap pixel that has a unit under it → plain attack-move/move, no flash.
- Command card never shows an armed "Attack" after a right-click.

Follow:
- Right-click your own unselected unit → green flash. Move that unit around → the follower trails it. Stop it, wait, move again → the follower stops near it and starts again.
- Right-click one of your selected units → the others follow it. That unit stays put, and its white ring comes back after the flash.
- Two followers on one target in a tight space → neither one loses the follow after jamming (timer guards).
- Follower in the middle of a follow: right-click an enemy → attacks. Right-click ground → moves. Right-click a different friendly → follows that one.
- Followed unit dies → follower goes idle and auto-acquires as normal. Shift-queued commands after the follow then run.
- An enemy attacks a follower → it does **not** fight back (by design, like Move).
- Save while following, reload, select nothing, move the followed unit → check for the `active_commander` crash above.
- Multiplayer: the client follows a host unit (and the reverse) → same behaviour on both peers.
