# Right-Click-to-Attack a Specific Unit (2026-09-20, reviewed 2026-10-25)

**Status (2026-11-02): applied and merged to `main` (PR #79).** Bugs 1-7 and the attack-move proposal landed in `a63dcfc`. The follow-up fixes and the Follow command from **`right_click_review_2_and_follow.md`** landed in `d29de81`/`491b853`. Right-click attack, attack-move onto a unit, and Follow all work in play-testing. **Read the review 2 doc for the current behaviour.** The "What's on the branch" section and the code snippets below describe the code as of this review and are kept for history.
**Status (2026-11-01):** Bugs 1-7 and the attack-move proposal were applied in `a63dcfc`. Attack-move onto a unit works in play-testing, but the right-click branch kept its old pre-query block, which broke plain right-click attacks. See **`right_click_review_2_and_follow.md`** for that fix, three more bugs, and the new Follow command.
**Original status:** First pass implemented on branch `right_click_attack` (commit `8ba33e7`). A 2026-10-25 review against the components refactor found the bugs listed below.
**Phase:** Phase 6, command/input polish.
**Relates to:** `src/player/Player.gd`, `src/globals/Command.gd`, `src/units/UnitStateMachine.gd`, `src/units/Unit.gd`, `src/globals/SaveLoadManager.gd`, `src/components/TargetingComponent.gd`.
**Follow-ups (same folder):**
- `attack_chase_pathfinding.md`: chase long-range targets along the navmesh instead of steering straight into walls.
- `attack_target_lost_in_fog.md`: drop a direct attack when the target leaves your team's vision, as StarCraft does.

---

## Components refactor: API mapping

The first draft of this doc was written before `completed/2026-10-18_unit-components/unit_components_refactor.md`. All targeting now goes through `unit.targeting` (`TargetingComponent`), and vision lists live on `unit.vision` (`VisionComponent`):

| Old (on `Unit`) | Now |
|---|---|
| `set_attack_target(t)` / `attack_target = weakref(t)` | `targeting.set_target(t)` |
| `attack_target = null` | `targeting.clear_target()` |
| `has_valid_attack_target()` / `attack_target.get_ref()` | `targeting.get_target()` (returns `null` if unset or freed) |
| `attack_target_within_range()` | `targeting.target_within_range()` |
| `closest_enemy_within_range()` / `best_enemy_target()` | `targeting.closest_enemy_within_range()` / `targeting.best_enemy_target()` |
| `possible_targets` | `vision.possible_targets` |

Always use `set_target()`/`clear_target()`. The `_target_ref` setter is what keeps the target's `attackers_count` correct, and melee slot scoring depends on that count.

---

## What's on the branch (and works)

> **Since changed (review 2 / Follow):**
> - A default right-click on an own or allied unit is now `FOLLOW` (green flash), not `MOVE`.
> - Ownerless units count as enemies (Bug D).
> - `flash_attack_target()` is now `flash_command_target(color)`, which takes `ATTACK_FLASH_COLOR` or `FOLLOW_FLASH_COLOR`. The flash lasts `TARGET_FLASH_DURATION`.
> - `target_path` is no longer only read when a command starts. An active `FOLLOW` re-reads it every tick (`_get_follow_target()`).
> - Save/load remaps it for both `ATTACK` and `FOLLOW` through `Command.targets_unit()`.

- `Command.Type.ATTACK` and `UnitStateMachine.Commands.ATTACK` are both **appended** to their enums. That's correct, because `SaveLoadManager` stores `active_command_type` as a raw int.
- `Command.target_path: NodePath` is carried through `to_dict()`/`from_dict()`, with `from_dict()` defaulting it to an empty `NodePath()`. It works across peers for the same reason `_execute_box_selection(unit_paths)` does: identical node names on every peer.
- `Player._query_unit_at_point()`: point query on the `MouseDetection` layer (mask 8).
- The right-click branch of `_queue_command_at_world_position()`: with nothing armed, an enemy under the cursor (`unit_owner.team != team`) becomes `ATTACK` and gets the red flash. Anything else becomes `MOVE`.
- `Unit.flash_attack_target()`: local-only red `$Selected` flash, killing any tween still running first.
- The `ENGAGING` lock-on: with `Commands.ATTACK`, the unit doesn't retarget onto closer enemies.
- **Save/load** (`_prepare_command_dict_for_save()` / `_resolve_command_target()`): correct against the components refactor. The surrounding loop already uses `attacker.targeting.set_target()` and `unit_instance.vision.possible_targets`. For a command that's already active at save time, only `targeting`'s restored target matters, because `target_path` is only read when a command starts.

**How it interacts with `TargetingComponent`, once Bug 1 is fixed:**
- A direct attack bypasses `vision.possible_targets`, so it can target units outside the attacker's own vision range. Own-unit targets (see the attack-move proposal) work the same way.
- The target's `attackers_count` goes up like any other target's, so other units' `best_enemy_target()` scoring sees it as more crowded. That's correct melee-crowding behaviour.
- A unit attacked by its own side never retaliates. IDLE auto-acquire uses `vision.possible_targets`, which only contains other owners' units.

---

## Bugs found in review (all fixed in `a63dcfc`)

### Bug 1: crash on the first right-click attack (must fix)

`UnitStateMachine.gd` still calls two `Unit` methods the components refactor removed:
- `:76`: `parent.set_attack_target(target)`
- `:167`: `parent.attack_target_within_range()`

Either line throws "Invalid call. Nonexistent function" as soon as an `ATTACK` command executes. Fix:

```gdscript
# :76
parent.targeting.set_target(target)
# :167
if parent.targeting.target_within_range():
```

Also delete the stale `NOTE: Once explicit right-click attack orders exist...` comment at `:175-176`. The `elif active_command_type == Commands.ATTACK` branch above it is that feature.

### Bug 2: units freeze with `ATTACK` still active, and shift queues stall (must fix)

`command_completed` is only emitted in the two `target.is_dying()` branches (`ENGAGING` `:162-165`, `ATTACKING` `:181-186`). Three other ways a direct attack can end never emit it:

1. **Target freed mid-chase:** in `ENGAGING`, `get_target()` returns `null` → `_set_state(State.IDLE)` with `active_command_type` still `ATTACK`.
2. **Target gone when the animation finishes:** `_on_AnimationPlayer_animation_finished` → `IDLE`, again with `ATTACK` still set.
3. **Target already dead when the command executes** (`_execute_command`, `:78-83`): sets `NONE` + `IDLE` but doesn't emit. Shift-queue "attack A, attack B", have B die before A, and the queue stops when A dies.

In cases 1 and 2, IDLE's `_get_transition()` has no case for `Commands.ATTACK`. The unit never auto-acquires again and its command queue never advances.

**Fix: one completion point in IDLE.** Every one of those endings goes through IDLE with `ATTACK` still set, so complete the command there and remove the scattered emits:

```gdscript
# _get_transition(), State.IDLE's match, after Commands.NONE:
			Commands.ATTACK:
				# Every way a direct attack ends (target died, was freed, or never
				# existed) lands here, so this is the one place it completes.
				active_command_type = Commands.NONE
				command_completed.emit()
```

- Delete the `if active_command_type == Commands.ATTACK: ... command_completed.emit()` blocks in `ENGAGING`'s and `ATTACKING`'s `is_dying()` branches. `ATTACKING`'s copy is also over-indented by two extra tabs.
- In `_execute_command()`'s "target not found" branch, set `active_command_type = Commands.ATTACK`, not `NONE`, and go to `IDLE`. It then completes on the next tick. This also avoids emitting `command_completed` from inside `_execute_command()`, which would recurse straight into the next queued command.

### Bug 3: unarmed units (Scout) play an attack they don't have

Every auto-acquire path checks `parent.stats.can_attack`. The `ATTACK` case in `_execute_command()` doesn't, so a selected Scout that's right-clicked onto an enemy will ENGAGE it and enter ATTACKING. Fix: treat it as a move to the click point:

```gdscript
		Command.Type.ATTACK:
			var target = parent.get_node_or_null(issued_command.target_path)
			if not parent.stats.can_attack:
				# Unarmed units just walk to where the target was clicked.
				active_command_type = Commands.MOVE
				parent.set_movement_target(issued_command.position)
				_set_state(State.MOVING)
			elif target != null and target != parent:
				active_command_type = Commands.ATTACK
				parent.targeting.set_target(target)
				_set_state(State.ENGAGING)
			else:
				# Target gone, or ourselves (see attack-move below). IDLE completes it next tick.
				active_command_type = Commands.ATTACK
				_set_state(State.IDLE)
```

This block includes the Bug 1 and Bug 2 fixes. `is_instance_valid(target)` is redundant after `get_node_or_null()`, which already returns `null` for a missing node. The `target != parent` check only matters once the attack-move proposal lands.

### Bug 4: `_query_unit_at_point()` returns `Node`

`var target_unit := _query_unit_at_point(world_position)` (`Player.gd:375`) infers the type `Node`, then reads `target_unit.unit_owner` and calls `target_unit.flash_attack_target()`. Neither exists on `Node`, so GDScript's analyzer will likely reject this at parse time, or at least flag it as unsafe. Fix: change the return type to `Unit` and use `var unit: Unit = hit.collider.get_parent()` inside. `Unit` is a `class_name`. The shift-click and input-QoL notes also assume this.

### Bug 5: the hit-test can click onto fogged and dying units

Fog of war hides enemies by setting `unit.visible = false` (`FogOfWar._update_enemy_unit_visibility`), not by disabling their hitboxes. Death disables the body's `CollisionShape2D`, but not `MouseDetection`. So right-clicking into fog can lock onto a hidden unit, and right-clicking a corpse that's mid-death-animation issues an attack that completes immediately. The first draft of this doc accepted the fog case "like box-selection". But box-selection only ever picks your own units, which are never fogged, and the attack-move proposal below makes this much easier to hit. Fix, inside the hit loop:

```gdscript
		if hit.collider.name == "MouseDetection":
			var unit: Unit = hit.collider.get_parent()
			# Fog of war hides enemies via 'visible', so this keeps you from clicking
			# onto units you can't see. Corpses mid-death-animation don't count either.
			if unit.visible and not unit.is_dying():
				return unit
```

Using `visible` is fine **here** because this runs only on the clicking player's machine, as input. Simulation code must not use it, because it's per-peer. See `attack_target_lost_in_fog.md`.

### Bug 6 (cosmetic): briefly arms `ATTACK` on the command card

The right-click branch calls `_set_pending_command_type(effective_command_type)` (`Player.gd:386`), then reads `pending_command_type` back into `Command.new()`, then resets to `NONE`. That passes `ATTACK` to `command_card.set_armed_command()`, which has no button for it, and flips the minimap's "armed" flag for a moment. Nothing visible breaks, but it's an unneeded round-trip. Build the command from the local variable instead. The `_build_click_command()` proposal below does this.

### Bug 7 (comment): stale `VisionRange` reference

`Player.gd:211-212` says the mask "keeps VisionRange's overlapping Area2D out of this query". `VisionRange` was deleted in the optimization pass. Trim the comment to just the layer note.

---

## Proposal: attack-move onto a hitbox becomes a direct attack (StarCraft rule)

**Behaviour:**

| Input | Lands on | Result |
|---|---|---|
| Right-click, nothing armed | Enemy unit (other team) | `ATTACK` that unit, red flash (on branch) |
| Right-click, nothing armed | Own/allied unit, or empty ground | `MOVE` to the point (on branch) |
| Attack-move (`A` + left-click, or `A` + right-click) | **Any** unit, own units included | `ATTACK` that unit, red flash (new) |
| Attack-move | Empty ground | `ATTACK_MOVE` to the point (unchanged) |
| Move / Patrol armed | Anything | That command at the point; hitboxes ignored |
| Any minimap click | Anything | Hitboxes ignored (new; see below) |

**One command builder for both mouse buttons (`Player.gd`).** Today only the right-click branch hit-tests. Pull the rules into one function, call it from both branches of `_queue_command_at_world_position()`, and add a `can_target_units` parameter:

```gdscript
# Builds the command for a click. Like StarCraft, a click that lands on a unit's
# hitbox can become a direct ATTACK on it:
# - Attack-move: any unit, including your own.
# - Default right-click (nothing armed): enemies only, otherwise it's a plain move.
# Move/Patrol ignore hitboxes. Minimap clicks pass can_target_units = false, since
# a minimap pixel covers too much ground to mean "that unit".
func _build_click_command(command_type: Command.Type, world_position: Vector2, can_target_units: bool) -> Command:
	var timestamp := Time.get_ticks_msec()
	if can_target_units and (command_type == Command.Type.ATTACK_MOVE or command_type == Command.Type.NONE):
		var target_unit := _query_unit_at_point(world_position)
		# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
		# about command authority.
		if target_unit != null and (command_type == Command.Type.ATTACK_MOVE or
				(target_unit.unit_owner != null and target_unit.unit_owner.team != team)):
			target_unit.flash_attack_target()
			return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)

func _queue_command_at_world_position(world_position: Vector2, button_index: int, is_shift_command: bool = false, can_target_units: bool = true) -> void:
	match button_index:
		MOUSE_BUTTON_LEFT:
			if pending_command_type != Command.Type.NONE:
				command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
				# ...rest of the branch unchanged...
		MOUSE_BUTTON_RIGHT:
			command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
			# ...rest of the branch unchanged (shift append / command_list, reset pending)...
```

This replaces the whole `target_path`/`effective_command_type` block in the right-click branch, which also fixes Bug 6. `_on_minimap_left_clicked`/`_on_minimap_right_clicked` pass `false, false` for `is_shift_command, can_target_units`.

**Design points:**
- **`NONE` vs `MOVE`:** a default right-click is the "smart" command and can become an attack. An explicitly armed Move (`M`) never does, which matches StarCraft.
- **Minimap:** one minimap pixel covers a lot of map. Attack-moving onto an army blob through the minimap would otherwise lock onto one arbitrary unit instead of attack-moving.
- **Self-target:** attack-moving a group onto one of its own selected members gives that member an order to attack itself. Bug 3's `target != parent` check makes it ignore the order (it completes through IDLE), and the rest of the group attacks it, as in StarCraft. Its `$Selected` ring has to come back after the flash. `flash_attack_target()` already restores `visible = selected`, so the guard the first draft called "shouldn't be reachable" now matters.
- **The `ATTACK` command's `position`** is the click point. `issue_units_command()` adds the flocking offset like for any command. It's only used by Bug 3's unarmed fallback.
- **Structures (future):** `_query_unit_at_point()` only knows `Unit`. Give structures a `MouseDetection` Area2D on layer 4 and widen the return type to a shared base. `_build_click_command()`, `ATTACK`, and save/load all go through `get_path()`/`targeting.get_target()`. Structures will need `is_dying()`, `unit_owner`, `visible`, `targeting.attackers_count` (or a guard in `TargetingComponent`'s setter), `set_last_attacker_team()`, `health_component` and `flash_attack_target()`, or a narrower shared interface.

**Required with it: friendly-fire bounty guard (`Unit.deal_damage`, `:291`).** `deal_damage()` calls `set_last_attacker_team()` on every hit, and `is_alive()` pays the score bounty to `last_attacker_team`. Once own units are targetable, killing your own unit would pay *your own team* its bounty. Fix:

```gdscript
	if target != null:
		var attacker_team = unit_owner.team if unit_owner else null
		# Attack-move can target your own units. Don't let killing one pay out
		# its score bounty to your own team.
		if target.unit_owner == null or attacker_team != target.unit_owner.team:
			target.set_last_attacker_team(attacker_team)
		target.health_component.receive_damage.rpc(damage)
```

If an enemy damaged the unit earlier, that enemy still gets credit for the kill. If nobody did, no bounty is paid.

---

## Known gaps

- **Long-range chase walks into walls:** `ENGAGING` uses `move_to_target()`, which steers in a straight line with sidestepping, not along the navmesh. Proposed fix: `attack_chase_pathfinding.md`.
- **Target walks into fog, and the attackers keep chasing it:** StarCraft drops the order. Proposed fix: `attack_target_lost_in_fog.md`.
- **Overlapping hitboxes:** the order of `intersect_point` results isn't defined, so in a dense blob the unit you get may not be the one drawn on top. Sort hits by y (or z) if that's noticeable.

---

## Testing checklist

(Superseded where they conflict by the checklist in `right_click_review_2_and_follow.md`.)

On the branch, after Bugs 1-7:
- Right-click an enemy (nothing armed) → units chase and attack it; its ring flashes red for `TARGET_FLASH_DURATION`, on the clicker's screen only.
- With units locked on, walk another enemy between them and the target → they keep chasing the original target.
- `M` or `P` + click on an enemy → move/patrol to that point, no attack.
- Right-click empty ground → plain move. (Right-click a friendly unit → **Follow** now, green flash; see review 2.)
- Right-click a fogged unit, or a corpse mid-death-animation → treated as empty ground (Bug 5).
- Select a Scout, right-click an enemy → walks there, no attack animation (Bug 3).
- Shift-right-click two enemies → attacks run in order. Then kill the second target *before* the first dies → when the first dies, the unit continues to any later queued commands instead of standing still (Bug 2).
- Have a target get freed while attackers are mid-chase → attackers go idle and auto-acquire again (Bug 2).
- Spam right-click the same enemy → the flash doesn't flicker.
- Shift-queue two attacks, save before the first finishes, reload, let the first target die → the second attack starts on the correct unit.
- Multiplayer: host and client both issue right-click attacks → same chase and kill on both peers.

After the attack-move proposal:
- `A` + left-click an enemy → direct attack (flash), not an attack-move.
- `A` + left-click one of your own unselected units → selected units attack it until it dies; nobody gets score for it; then they go idle and auto-acquire as normal.
- `A` + left-click one of your selected units → that unit stays put and keeps its white ring after the flash; the others attack it.
- `A` + left-click empty ground → normal attack-move.
- `A` + minimap click over a unit → normal attack-move, no lock-on.
