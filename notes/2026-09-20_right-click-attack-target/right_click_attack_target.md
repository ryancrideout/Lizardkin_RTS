# Right-Click-to-Attack a Specific Enemy Unit (2026-09-20)

**Status:** Design proposal with full code, not yet applied. Written for the Phase 6 roadmap line "Be able to target an enemy unit by right clicking on it" / "if you right click on an enemy unit, it defaults to an attack," plus the requested visual feedback (a red flash of the target's `$Selected` ring).
**Phase:** Phase 6, command/input polish.
**Relates to:** `src/player/Player.gd` (right-click input handling), `src/globals/Command.gd`, `src/units/UnitStateMachine.gd`, `src/units/Unit.gd`. Reuses the `MouseDetection` collision-layer scoping already established for box-selection (`first_playtest_findings.md` Finding 3, now fixed — see `2026-09-20_optimization-pass/optimization_and_polish_plan.md` Part 1).

---

## What's missing today

Right-click currently has **no concept of clicking on a unit at all** — it's purely a position command. `Player._queue_command_at_world_position()`'s `MOUSE_BUTTON_RIGHT` branch (`Player.gd:344-354`) does exactly one thing: if nothing's explicitly armed, arm `MOVE`; then issue whatever command type is armed (`MOVE`, or `ATTACK_MOVE`/`PATROL`/etc. if you'd pressed a command-card button first) at the raw world position you clicked. Right-clicking directly on an enemy today just walks your units to that enemy's location — if the enemy is standing still and inside `attack_range` when a unit's `closest_enemy()`/`closest_enemy_within_range()` opportunistically fires, it'll get engaged, but there's no deliberate "attack *this* unit" order, and no way to force a unit to chase one specific target through a crowd of others.

There's also no way today to reference a *specific unit* from a `Command` at all — `Command` (`src/globals/Command.gd`) only carries `type`, `position`, `timestamp`. `attack_target` on `Unit.gd` is only ever set by proximity scans (`closest_enemy()`) or by `SaveLoadManager` restoring a save — never by a direct player order.

---

## Design

### 1. Give `Command` a way to reference a target unit

Add a `target_path: NodePath` field, and a new `Command.Type.ATTACK`. **Append `ATTACK` at the end of the enum, don't insert it in the middle** — `SaveLoadManager.save_units()` persists `unit.state_machine.active_command_type` (the analogous `UnitStateMachine.Commands` enum, see step 3) as a raw int, so inserting a new value before existing ones would silently reassign the int values of everything after it and corrupt the `active_command_type` field on any save file written before this change. Same caution applies to `UnitStateMachine.Commands` below.

```gdscript
# src/globals/Command.gd
extends RefCounted

class_name Command

enum Type {
	NONE,
	MOVE,
	ATTACK_MOVE,
	PATROL,
	HOLD,
	STOP,
	ATTACK, # appended, not inserted - see save-file note above
}

var type: Command.Type
var position: Vector2
var timestamp: int
var target_path: NodePath

func _init(p_type: Command.Type = Command.Type.NONE, p_position: Vector2 = Vector2.ZERO, p_timestamp: int = 0, p_target_path: NodePath = NodePath()) -> void:
	type = p_type
	position = p_position
	timestamp = p_timestamp
	target_path = p_target_path

func to_dict() -> Dictionary:
	return {"type": type, "position": position, "timestamp": timestamp, "target_path": target_path}

static func from_dict(data: Dictionary) -> Command:
	return Command.new(data.type, data.position, data.timestamp, data.get("target_path", NodePath()))
```

`NodePath` is already trusted for exactly this purpose elsewhere in the codebase — `Player._execute_box_selection(unit_paths: Array[NodePath])` resolves unit references the same way across peers via `get_node_or_null()`. This isn't a new pattern, just a second use of an existing one.

### 2. Hit-test the right-click, once, at the single choke point all right-clicks already go through

`_queue_command_at_world_position()` is already the single function every right-click path funnels through — plain right-click (`_read_and_queue_command`), shift-right-click (`_read_shift_command`), and minimap-right-click (`_on_minimap_right_clicked`) all call it. Putting the hit-test here means all three get it for free, with one change instead of three.

```gdscript
# src/player/Player.gd

func _query_unit_at_point(world_position: Vector2) -> Node:
	var space = get_world_2d().direct_space_state
	var query = PhysicsPointQueryParameters2D.new()
	query.position = world_position
	query.collide_with_bodies = false
	query.collide_with_areas = true
	# Same dedicated MouseDetection layer box-selection already scopes to (layer 4 / mask 8) -
	# keeps VisionRange's overlapping Area2D out of this query too.
	query.collision_mask = 8
	var hits := space.intersect_point(query, 8)
	for hit in hits:
		if hit.collider.name == "MouseDetection":
			return hit.collider.get_parent()
	return null
```

Then in `_queue_command_at_world_position()`, only change the `MOUSE_BUTTON_RIGHT` branch, and only the "nothing explicitly armed" case — if the player has armed `Patrol`/`Attack-Move`/etc. from the command card, a right-click still confirms *that* command at the clicked position, unchanged. The hit-test only changes what "default" right-click means:

```gdscript
		MOUSE_BUTTON_RIGHT:
			var target_path: NodePath = NodePath()
			var effective_command_type := pending_command_type
			if effective_command_type == Command.Type.NONE:
				var target_unit := _query_unit_at_point(world_position)
				# "Enemy" here means not on my team - deliberately unit_owner.team, not
				# valid_commanders (which is about direct command authority, not team
				# membership; using valid_commanders here would let you "attack" a
				# teammate's units in any future multi-player-per-team mode).
				if target_unit != null and target_unit.unit_owner != null and target_unit.unit_owner.team != team:
					effective_command_type = Command.Type.ATTACK
					target_path = target_unit.get_path()
					target_unit.flash_attack_target()
				else:
					effective_command_type = Command.Type.MOVE
				_set_pending_command_type(effective_command_type)
			command_issued = Command.new(effective_command_type, world_position, Time.get_ticks_msec(), target_path)
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			_set_pending_command_type(Command.Type.NONE)
```

Note this reuses `team` (`Player.gd:10`) as the friend/foe test, matching how `FogOfWar._update_enemy_unit_visibility()` already decides friend-vs-enemy (`unit.unit_owner.team == local_team`) — a team question, not a "can I command it" question.

**Minimap right-clicks:** they flow through the exact same function with a world-space position converted from minimap coordinates, so they're covered automatically. In practice a minimap click's precision makes landing exactly on a unit's small `MouseDetection` hitbox essentially never happen, so this is a "free" consistency win, not something that needs separate handling or testing.

**Fog of war note:** this hit-test runs against the physics `Area2D`, which isn't gated by `Unit.visible` (Fog of War hides enemies by toggling `visible`, not by disabling their collision shapes — see `roadmap` memory's fog design notes: visual-only fog was a deliberate choice, matching how classic RTS engines did it, maphacks-as-accepted-tradeoff included). So it's theoretically possible to blindly right-click into fogged territory and land an attack order on a hidden unit if you already know exactly where it is. This isn't a new gap — box-selection has had the identical property since it was built — so it's not worth treating as a bug to fix here.

### 3. `UnitStateMachine` — execute the command, and keep a targeted attack locked onto its target

Add `ATTACK` to the local `Commands` enum, appended at the end for the same save-file reason as step 1:

```gdscript
enum Commands {
	NONE,
	MOVE,
	ATTACK_MOVE,
	HOLD,
	PATROL,
	ATTACK, # appended, not inserted
}
```

`_execute_command()` gains a case that resolves the target and enters `ENGAGING` (mirrors the existing `HOLD`/`STOP` pattern of falling back gracefully if there's nothing to do):

```gdscript
		Command.Type.ATTACK:
			active_command_type = Commands.ATTACK
			var target = parent.get_node_or_null(issued_command.target_path)
			if target != null and is_instance_valid(target):
				parent.set_attack_target(target)
				_set_state(State.ENGAGING)
			else:
				# Target already gone by the time this executed (died between click and
				# RPC arrival, or - see the save/load note below - a stale path from a
				# reloaded, previously-queued command). Just idle out instead of erroring.
				active_command_type = Commands.NONE
				_set_state(State.IDLE)
```

The important behavioral change is in `_get_transition()`'s `ENGAGING` branch. Today it always retargets to whatever `closest_enemy_within_range()` returns, which is correct for opportunistic engagement (an idle/attack-moving unit picking a fight) but wrong for a deliberately targeted attack — a unit ordered to attack a specific enemy shouldn't get distracted by a closer one wandering past on the way there. Branch on `active_command_type` to tell the two cases apart:

```gdscript
		State.ENGAGING:
			if not parent.has_valid_attack_target():
				_set_state(State.IDLE)
			elif parent.attack_target.get_ref().is_dying():
				_set_state(State.IDLE)
				parent.attack_target = null
				if active_command_type == Commands.ATTACK:
					active_command_type = Commands.NONE
					command_completed.emit()
			elif active_command_type == Commands.ATTACK:
				if parent.attack_target_within_range():
					_set_state(State.ATTACKING)
				# else: keep closing on the specific commanded target - do NOT retarget.
			elif parent.closest_enemy_within_range() != null:
				parent.attack_target = weakref(parent.closest_enemy_within_range())
				_set_state(State.ATTACKING)
```

And the same `command_completed` bookkeeping needs adding to `State.ATTACKING`'s existing death-handling branch (`UnitStateMachine.gd:150-153`), so a shift-queued command after a targeted attack actually starts once the target dies — today this branch only does the state transition, since nothing before this needed `active_command_type`/`command_completed` here at all:

```gdscript
		State.ATTACKING:
			if parent.has_valid_attack_target():
				if parent.attack_target.get_ref().is_dying():
					_set_state(State.IDLE)
					parent.attack_target = null
					if active_command_type == Commands.ATTACK:
						active_command_type = Commands.NONE
						command_completed.emit()
```

**Why this is the only state-machine change needed:** `State.ENGAGING`'s existing `_state_logic()` (`move_to_target(parent.attack_target.get_ref().position)`) already re-reads the target's *live* position every tick, so chasing a moving target "just works" with zero changes there. `_execute_command()`'s existing shift-queue plumbing (`process_command()`) already treats every `Command.Type` uniformly, so shift-queueing "attack this unit, then attack that one" falls out for free once `command_completed` fires correctly.

### 4. The red "target acquired" flash

This is purely local, cosmetic feedback for the player who issued the click — not networked, not visible to other peers, exactly like a UI affordance rather than a gameplay event. It reuses the same `$Selected` sprite `select()`/`deselect()` already toggle, since that's already the "ring under this unit" visual, but needs its own transient color instead of `select()`'s permanent white/default:

```gdscript
# src/units/Unit.gd

const TARGET_FLASH_COLOR := Color(1, 0, 0, 1)
const TARGET_FLASH_DURATION := 0.3

var _target_flash_tween: Tween = null

func flash_attack_target() -> void:
	if _target_flash_tween and _target_flash_tween.is_valid():
		_target_flash_tween.kill()
	$Selected.modulate = TARGET_FLASH_COLOR
	$Selected.visible = true
	_target_flash_tween = create_tween()
	_target_flash_tween.tween_interval(TARGET_FLASH_DURATION)
	_target_flash_tween.tween_callback(func():
		$Selected.modulate = Color.WHITE
		$Selected.visible = selected
	)
```

Notes on the two small deliberate details:
- **Killing any in-flight tween first** matters because right-click is spammable — clicking the same or a different enemy again before a flash finishes would otherwise leave two tweens racing to set `$Selected`'s final state, and the earlier one can stomp the later flash.
- **Restoring `visible = selected` instead of hardcoding `false`** is a cheap correctness guard rather than an assumption — nothing in the current ownership model lets you target a unit that's also genuinely selected (you can only attack-target enemies, and `select()`/`deselect()` only ever runs on units you command), so this branch shouldn't be reachable today, but it's a one-word difference to make it fail safe instead of silently hiding a real selection ring if that assumption ever changes.
- This is the first use of `Tween`/`create_tween()` anywhere in the codebase (confirmed via a repo-wide search) — nothing to be consistent with, just Godot's standard pattern.

---

## Save/load: making a queued `ATTACK` command's target survive a reload

**The edge case:** a shift-queued `ATTACK` command still sitting unexecuted in `command_queue` at save time won't resolve correctly after a load. Walking through why: for a command that's **already active** at save time, this doesn't actually matter — `_execute_command()` only ever reads `target_path` once, at the moment the RPC first arrives, to call `parent.set_attack_target(target)`; after that, everything (`ENGAGING`'s movement, the range checks) reads `parent.attack_target` directly, and *that* weakref is already correctly reconstructed on load through `SaveLoadManager`'s existing `attack_target_index` scheme, independent of whatever's sitting in `active_command`. The gap is narrower: it only bites a command still waiting in `command_queue` from a shift-order that hasn't started yet — if that gets popped and `_execute_command()`'d after a load, its `target_path` is stale and won't resolve against the freshly-instantiated unit tree.

**Given this will plausibly come up** (shift-queueing two or three attack orders back-to-back is a completely normal thing to do the moment right-click-to-attack exists, and saving mid-battle is exactly when a queue is most likely to be non-empty), it's worth fixing properly rather than leaving it as an accepted trade-off. And it turns out to be small: `SaveLoadManager` already solved the general "how do I reference another unit across a save/load boundary" problem for `attack_target_index`/`possible_target_indices` — a save-order index, resolved through `index_by_instance_id` once every unit has been freshly instantiated. This is a direct extension of that exact same pattern to two more fields, not new architecture.

**On save**, swap a command's `target_path` for a `target_index` (using the `index_by_instance_id` map `save_units()` already builds) — a `NodePath` captured before the save is meaningless against a tree that gets rebuilt from scratch on load, so there's no reason to even persist it:

```gdscript
# SaveLoadManager.gd
# A command's target_path (a NodePath) can't survive a save/load round-trip - the reloaded
# unit tree is freshly instantiated and won't share the same paths. Mirrors how
# attack_target/possible_targets are made save-safe below: swap the live NodePath for a
# save-order index (the same index_by_instance_id used for those), and resolve it back
# into a real NodePath once every unit exists again - see load_game()'s resolution loop.
func _prepare_command_dict_for_save(command_dict: Dictionary, unit: Node, index_by_instance_id: Dictionary) -> Dictionary:
	var prepared: Dictionary = command_dict.duplicate()
	prepared.erase("target_path")
	if prepared.type == Command.Type.ATTACK:
		var target_node = unit.get_node_or_null(command_dict.target_path)
		if target_node != null and index_by_instance_id.has(target_node.get_instance_id()):
			prepared.target_index = index_by_instance_id[target_node.get_instance_id()]
		else:
			prepared.target_index = -1
	return prepared
```

Then in `save_units()`, route both `active_command` and every `command_queue` entry through it (previously these two lines just appended the raw dicts):

```gdscript
		if unit.state_machine.active_command != null:
			unit_data_copy.active_command = _prepare_command_dict_for_save(unit.state_machine.active_command, unit, index_by_instance_id)
		else:
			unit_data_copy.active_command = null

		for command_dict in unit.state_machine.command_queue:
			unit_data_copy.command_queue.append(_prepare_command_dict_for_save(command_dict, unit, index_by_instance_id))
```

(Applying this to `active_command` too, even though its `target_path` is never re-read, isn't wasted work — it's what lets one shared helper handle both cases instead of special-casing "skip active_command," and it's an incidental correctness improvement in its own right: `command_queue` entries were previously appended as the *same live dict objects* the running state machine still holds a reference to, rather than a copy.)

**On load**, resolve `target_index` back into a real `NodePath` once every unit for this load has been instantiated. This doesn't need a new pass — it slots directly into the loop `load_game()` already runs for this exact purpose (resolving `attack_target`/`possible_targets`), since a queued command can reference a unit with a higher save-index than the one that queued it, which is exactly why that existing loop is already deferred until after every unit exists:

```gdscript
# SaveLoadManager.gd
# Counterpart to _prepare_command_dict_for_save() - turns a saved target_index back into a
# real NodePath now that every unit for this load has been instantiated. Mutates the dict
# in place - command_dict here is the actual Dictionary object load_data() already assigned
# into the unit's state_machine.active_command / command_queue, not a copy, so there's
# nothing to write back.
func _resolve_command_target(command_dict, unit_parameters: Dictionary) -> void:
	if command_dict == null:
		return
	if command_dict.type == Command.Type.ATTACK:
		var target_index = command_dict.get("target_index", -1)
		if target_index >= 0 and unit_parameters.has(target_index):
			command_dict.target_path = unit_parameters[target_index].unit_object.get_path()
		else:
			command_dict.target_path = NodePath()
```

```gdscript
		# Set the attack_target parameter and possible_targets for units
		for key in unit_parameters.keys():
			var parameters = unit_parameters[key]
			var unit_instance = parameters.unit_object
			for attacker in parameters.attackers:
				attacker.set_attack_target(unit_instance)
			# Add the units in the possible targets
			for target_index in parameters.possible_target_indices:
				unit_instance.possible_targets.append(unit_parameters[target_index].unit_object)
			# Resolve any queued/active ATTACK command's target back into a real NodePath -
			# can't do this during the instantiation pass above, since a queued command may
			# reference a unit with a higher save-index that doesn't exist yet at that point.
			_resolve_command_target(unit_instance.state_machine.active_command, unit_parameters)
			for command_dict in unit_instance.state_machine.command_queue:
				_resolve_command_target(command_dict, unit_parameters)
```

That's the whole fix — two small helper functions plus a two-line addition to a loop that already exists for the identical purpose. `_execute_command()`'s ATTACK case (step 3 above) needs no changes at all: by the time it ever runs on a reloaded, popped command, `target_path` has already been made valid again by this loop, and its existing "target not found → idle out" fallback still stands as the correct behavior for the genuinely-dead-end case (the target died before the save happened at all, so `target_index` resolves to `-1`).

**Test:** select a couple of units, shift-right-click two different enemies (queuing two attack orders), save immediately (before the first one finishes), reload, and confirm the second attack order actually starts against the correct enemy once the first target dies — not idling out.

---

## Testing checklist

- Select one or more units, right-click an enemy directly (nothing armed) → units path to and attack that specific enemy; its `$Selected` ring flashes red for ~0.3s on the clicking player's screen only.
- With units mid-attack on a specific target, another enemy wanders between them and the target → units keep closing on the originally-commanded target, not the closer one (this is the behavior the `ENGAGING` branch change above exists to produce — confirm it actually holds, since it's the one part of this design that changes existing opportunistic-engage behavior).
- Right-click an enemy while `Patrol` (or `Attack-Move`, `Move`) is armed from the command card → the armed command still executes at the clicked position; it does not get hijacked into a direct attack. (This is what the `if effective_command_type == Command.Type.NONE` guard exists to preserve.)
- Shift-right-click a sequence of two enemies → both attack orders queue and execute in order, including starting the second one once the first target dies (this is what the added `command_completed.emit()` calls exist to make work).
- Right-click empty ground, right-click a friendly unit, right-click while nothing is selected → all still behave exactly as before (plain move / no-op).
- Spam right-click the same enemy several times quickly → the flash doesn't stutter/flicker oddly (tests the tween-killing guard).
- Shift-right-click two enemies, save before the first attack order finishes, reload, let the first target die → the second queued attack order starts against the correct enemy instead of idling out (tests the save/load `target_index` round-trip above).
