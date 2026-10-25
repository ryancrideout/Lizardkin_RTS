# Unit.gd components refactor (2026-10-18)

**Follow-up PR, not part of `optimizations_first_pass`.**

**Before starting:**
- `optimizations_first_pass` must be merged with its wrap-up checklist done: `VisionRange` deleted, debug code removed, `_is_a_closer_than_b()` removed. See `notes/2026-10-03_stress-test-profiling/wrap_up_checklist.md`.
- This doc's line references and "before" snippets assume that cleanup has happened.

**Goal:** a pure refactor with **no behaviour changes**. Move vision and targeting out of `Unit.gd` into two child-node components:
- `VisionComponent`
- `TargetingComponent`

They use the same pattern as `HealthComponent` and `AnimationController`: a child node that reaches its unit through `get_parent()`.

---

## Why

`Unit.gd` is about 400 lines doing five jobs. Two of those jobs are self-contained and growing:

| Job | Where it goes |
|---|---|
| **Vision:** timed `intersect_shape` scan, `possible_targets`, `units_in_vision_range` | `VisionComponent` |
| **Targeting:** `attack_target` + setter, `attackers_count`, melee slot scoring, closest/best enemy, retargeting | `TargetingComponent` |
| **Steering:** `move_to_target`, sidestep, rays, `move_along_path`, progress checks | **stays in `Unit`** |
| **Identity:** owner, color, selection, stats, load | stays in `Unit` |
| **Life and death:** `is_alive`, `deal_damage`, bounty | stays in `Unit` |

**Why these two:**
- **Ranged units are on the roadmap.** They'll reuse the vision scan for target acquisition and need *different* targeting rules. The existing `NOTE` already says ranged units should skip the melee slot penalty.
- With targeting in its own component, ranged units can later get a subclass or a flag on the component without touching `Unit.gd`.

**Why steering stays in `Unit`:** it's tied to the `CharacterBody2D` itself (`velocity`, `move_and_slide()`, the rays). A steering component would reach back into its parent on almost every line, which buys nothing. Revisit only if it keeps growing.

**Why `deal_damage()` stays in `Unit`:** the AnimationPlayer method tracks in all 4 unit scenes call `deal_damage` on the unit root. Moving it means editing every attack animation track.

**End state:** `Unit.gd` drops to roughly 290 lines. Appendix A has the full file.

---

## Scenes: how components are added

The 4 unit scenes are **standalone**, not inherited from `Unit.tscn`:
- `Unit.tscn`
- `Lizardkin.tscn`
- `LizardkinScout.tscn`
- `Deathknight.tscn`

So every new component node has to be added to **all 4**. Following `HealthComponent`, each component gets its own small scene in `src/components/`, which you then instance into each unit scene.

**Node names matter.** `Unit.gd` finds the components with `$VisionComponent` and `$TargetingComponent`, so the instanced nodes must keep exactly those names.

**Node order:** put both components **above `UnitStateMachine`** in each unit scene.
- Godot runs `_physics_process` in tree order.
- Today the vision scan runs in `Unit._physics_process`, which is *before* the state machine.
- Keeping the component above the state machine preserves that exact order.
- It isn't critical, since the scan only runs every 0.2 s, but it keeps "no behaviour change" true.

---

## Step 1: `VisionComponent` (commit 1)

### 1a. New script: `src/components/VisionComponent.gd`

```gdscript
extends Node

class_name VisionComponent

# Vision is polled on a timer rather than monitored by an Area2D: in dense
# armies, always-on vision areas created tens of thousands of physics pairs.
const SCAN_INTERVAL := 0.2
# Large enough for a Scout (425 vision) looking into a 400-unit blob.
const MAX_RESULTS := 256

var possible_targets: Array = []
var units_in_vision_range: Array = []
var _query: PhysicsShapeQueryParameters2D
var _scan_cooldown := 0.0

@onready var unit: Unit = get_parent()

func initialize(vision_range: float) -> void:
	var shape := CircleShape2D.new()
	shape.radius = vision_range
	_query = PhysicsShapeQueryParameters2D.new()
	_query.shape = shape
	_query.collide_with_bodies = true
	_query.collide_with_areas = false
	# Unit bodies live on layer 1.
	_query.collision_mask = 1
	_query.exclude = [unit.get_rid()]
	# Stagger units so they don't all scan on the same physics tick.
	_scan_cooldown = randf() * SCAN_INTERVAL

func _physics_process(delta: float) -> void:
	_scan_cooldown -= delta
	if _scan_cooldown <= 0.0:
		_scan_cooldown += SCAN_INTERVAL
		_scan()

func _scan() -> void:
	_query.transform = Transform2D(0.0, unit.global_position)
	var results := unit.get_world_2d().direct_space_state.intersect_shape(_query, MAX_RESULTS)
	possible_targets.clear()
	units_in_vision_range.clear()
	for result in results:
		var body = result.collider
		if body == null or not body.is_in_group("Unit"):
			continue
		# NOTE: This is checking for the Player node's identity, not
		# team identity. This will have to change for Co-Op mode.
		if body.unit_owner != unit.unit_owner:
			possible_targets.append(body)
		units_in_vision_range.append(body)
```

**Why `unit` is typed `Unit`:** without the type, `unit.global_position` and friends are Variants, and `:=` can't infer a type from a Variant. Typing it keeps the same `:=` style `Unit.gd` already uses.

**Startup order (no action needed):** `initialize()` is called from `Unit._ready()`. Children are readied before their parent, so `unit` is already set by then.

### 1b. New scene: `src/components/VisionComponent.tscn`
1. Scene → New Scene → **Other Node** → `Node`.
2. Rename the root to `VisionComponent`.
3. Attach `VisionComponent.gd`.
4. Save as `src/components/VisionComponent.tscn`.

### 1c. Add it to the 4 unit scenes
In each of `Unit.tscn`, `Lizardkin.tscn`, `LizardkinScout.tscn` and `Deathknight.tscn`:
1. Select the root.
2. **Instantiate Child Scene** → `VisionComponent.tscn`.
3. Drag it above `UnitStateMachine`.
4. Save.

### 1d. `src/units/Unit.gd`

**Delete** these two variables:
```gdscript
var possible_targets: Array = []
var units_in_vision_range: Array = []
```

**Delete** the vision constants and variables:
```gdscript
# Vision is polled on a timer rather than monitored by an Area2D: in dense
# armies, always-on vision areas created tens of thousands of physics pairs.
const VISION_SCAN_INTERVAL := 0.2
# Large enough for a Scout (425 vision) looking into a 400-unit blob.
const VISION_MAX_RESULTS := 256
var _vision_query: PhysicsShapeQueryParameters2D
var _vision_scan_cooldown := 0.0
```

**Delete** these three functions entirely:
- `_physics_process()`
- `_initialize_vision_query()`
- `_scan_vision()`

**Add** to the `@onready` block, under `multiplayer_synchronizer`:
```gdscript
@onready var vision = $VisionComponent
```

**Change** `_initialize_stats()` so its last line hands the radius to the component:
```gdscript
func _initialize_stats():
	movement_speed = stats.movement_speed
	attack_range = stats.attack_range
	damage = stats.damage
	score_bounty = stats.score_bounty
	health_component.initialize_healthbar(stats.max_health)
	vision.initialize(stats.vision_range)
```

**Change** the loop in `_less_crowded_side()`:
```gdscript
	for unit in vision.units_in_vision_range:
```

**Change** the loops in `closest_enemy()` and `best_enemy_target()`. This is temporary: both functions move out in Step 2.
```gdscript
	for target in vision.possible_targets:
```

### 1e. `src/player/FogOfWar.gd`, in `_update_enemy_unit_visibility()`
```gdscript
	for unit in team_units:
		for seen in unit.vision.units_in_vision_range:
```

### 1f. `src/globals/SaveLoadManager.gd`

**Load**, in the "Set the attack_target parameter and possible_targets" loop:
```gdscript
			# Add the units in the possible targets
			for target_index in parameters.possible_target_indices:
				unit_instance.vision.possible_targets.append(unit_parameters[target_index].unit_object)
```

**Save**, in `save_units()`:
```gdscript
		for target in unit.vision.possible_targets:
			if is_instance_valid(target):
				unit_data_copy.possible_target_indices.append(index_by_instance_id[target.get_instance_id()])
```

The save format is unchanged, so old saves still load.

### 1g. Check before committing
- [ ] `grep -rn "possible_targets\|units_in_vision_range" src ui maps` only hits `VisionComponent.gd`, `FogOfWar.gd`, `SaveLoadManager.gd`, and (until Step 2) the two loops in `Unit.gd`.
- [ ] Skirmish: idle units still auto-engage nearby enemies, and attack-move still stops to fight.
- [ ] Fog of War: enemy units appear and disappear as your units approach and leave.
- [ ] 200v200: back ranks still sidestep around the front line (this uses `units_in_vision_range`).
- [ ] Save mid-fight, then Load. Combat resumes.

---

## Step 2: `TargetingComponent` (commit 2)

### API changes at a glance

| Old (on `Unit`) | New |
|---|---|
| `unit.attack_target = weakref(x)` | `unit.targeting.set_target(x)` |
| `unit.set_attack_target(x)` | `unit.targeting.set_target(x)` |
| `unit.attack_target = null` | `unit.targeting.clear_target()` |
| `unit.has_valid_attack_target()` + `unit.attack_target.get_ref()` | `unit.targeting.get_target()` (returns `null` if none or freed) |
| `unit.attack_target_within_range()` | `unit.targeting.target_within_range()` |
| `unit.closest_enemy()` | `unit.targeting.closest_enemy()` |
| `unit.closest_enemy_within_range()` | `unit.targeting.closest_enemy_within_range()` |
| `unit.best_enemy_target()` | `unit.targeting.best_enemy()` |
| `unit.reconsider_attack_target()` | `unit.targeting.reconsider_target()` |
| `target.attackers_count` | `target.targeting.attackers_count` |

**Why `get_target()` replaces the old two-step check:** almost every call site did `has_valid_attack_target()` followed by `attack_target.get_ref()`. Returning the live node or `null` folds those into one call, so callers never touch the `WeakRef`.

### 2a. New script: `src/components/TargetingComponent.gd`

```gdscript
extends Node

class_name TargetingComponent

# --- Melee crowd behaviour ---
# How many melee attackers fit around one target before it counts as "full".
# NOTE: Ranged units (future) should probably skip the slot penalty.
const MELEE_SLOTS := 4
# A full target scores this many pixels "farther away" per extra attacker, so
# back ranks pick open enemies along the line and on the flanks instead.
const FULL_TARGET_PENALTY := 48.0
# Only switch targets when the new one scores at least this much better.
const RETARGET_MARGIN := 16.0

# How many units currently have this unit as their target.
var attackers_count := 0

# Every assignment goes through this setter so the target's attackers_count
# stays correct, no matter which code path sets or clears it.
var _target_ref: WeakRef = null:
	set(value):
		var old_target = _target_ref.get_ref() if _target_ref != null else null
		if old_target != null:
			old_target.targeting.attackers_count -= 1
		_target_ref = value
		var new_target = _target_ref.get_ref() if _target_ref != null else null
		if new_target != null:
			new_target.targeting.attackers_count += 1

@onready var unit: Unit = get_parent()

func set_target(target) -> void:
	_target_ref = weakref(target)

func clear_target() -> void:
	_target_ref = null

# Returns the current target, or null if there isn't one or it has been freed.
func get_target():
	if _target_ref == null:
		return null
	var target = _target_ref.get_ref()
	if not is_instance_valid(target):
		return null
	return target

func target_within_range() -> bool:
	var target = get_target()
	return target != null and target.position.distance_to(unit.position) < unit.attack_range

func closest_enemy():
	var closest = null
	var closest_distance := INF
	for target in unit.vision.possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var distance := unit.position.distance_squared_to(target.position)
		if distance < closest_distance:
			closest_distance = distance
			closest = target
	return closest

func closest_enemy_within_range():
	var enemy = closest_enemy()
	if enemy != null and enemy.position.distance_to(unit.position) < unit.attack_range:
		return enemy
	return null

# Like closest_enemy(), but avoids enemies that already have a full ring of
# melee attackers, so units spread along the front instead of queueing.
func best_enemy():
	var best = null
	var best_score := INF
	for target in unit.vision.possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var score := _score(target)
		if score < best_score:
			best_score = score
			best = target
	return best

func _score(target) -> float:
	var score := unit.position.distance_to(target.position)
	var attackers: int = target.targeting.attackers_count
	# Don't count ourselves as crowding our own target.
	if get_target() == target:
		attackers -= 1
	if attackers >= MELEE_SLOTS:
		score += FULL_TARGET_PENALTY * (attackers - MELEE_SLOTS + 1)
	return score

# Called every tick while ENGAGING: switch to a better (less crowded / closer)
# enemy if there is one, with a margin so units don't flip-flop.
func reconsider_target() -> void:
	var current = get_target()
	var best = best_enemy()
	if best == null or best == current:
		return
	if current == null or _score(best) < _score(current) - RETARGET_MARGIN:
		set_target(best)

func _exit_tree() -> void:
	# Give back our slot on the target so its attackers_count doesn't leak.
	clear_target()
```

**Gotchas to keep in mind:**
- **Read `unit.vision` at call time, never in an `@onready`.** Children are readied before the parent, so when `TargetingComponent._ready()` runs, the unit's own `@onready var vision` hasn't been assigned yet. Every method above reads `unit.vision` when it's called, by which point the unit is ready.
- **`attackers_count` lives on the *target's* component**, so the setter writes `old_target.targeting.attackers_count`, not `old_target.attackers_count`.
- **`_target_ref` must stay the single source of truth.** Never add a second "current target" variable anywhere else; the count depends on every assignment going through the setter.

### 2b. New scene: `src/components/TargetingComponent.tscn`
Same steps as 1b: a root `Node` named `TargetingComponent` with `TargetingComponent.gd` attached, saved as `src/components/TargetingComponent.tscn`.

### 2c. Add it to the 4 unit scenes
Same steps as 1c: instance it into each unit scene, put it above `UnitStateMachine`, and save.

### 2d. `src/units/Unit.gd`

**Delete** the `attack_target` property and its setter, along with its comment:
```gdscript
# Every assignment goes through this setter so the target's attackers_count
# stays correct, no matter which code path sets or clears it.
var attack_target = null:
	set(value):
		...
```

**Delete** the three targeting constants (`MELEE_SLOTS`, `FULL_TARGET_PENALTY`, `RETARGET_MARGIN`) with their comments, and `attackers_count` with its comment.

**Rename** the section header above the remaining sidestep constants. It now covers only sidestepping:
```gdscript
# --- Melee sidestepping ---
```

**Delete** these functions entirely:
- `set_attack_target()`
- `closest_enemy()`
- `closest_enemy_within_range()`
- `best_enemy_target()`
- `_target_score()`
- `reconsider_attack_target()`
- `attack_target_within_range()`
- `has_valid_attack_target()`
- `_exit_tree()`

**Add** to the `@onready` block, under `vision`:
```gdscript
@onready var targeting = $TargetingComponent
```

**Replace** `deal_damage()`:
```gdscript
func deal_damage() -> void:
	# NOTE: Damage is dealt via Method Track in the AnimationPlayer.
	# Every peer plays the attack animation, but only the host applies damage,
	# the same way only the host declares deaths.
	if not is_multiplayer_authority():
		return
	var target = targeting.get_target()
	if target != null:
		target.set_last_attacker_team(unit_owner.team if unit_owner else null)
		target.health_component.receive_damage.rpc(damage)
```

### 2e. `src/units/UnitStateMachine.gd`

**`_execute_command()`**, first line:
```gdscript
func _execute_command(issued_command: Dictionary):
	parent.targeting.clear_target()
	active_command = issued_command
```

**`_state_logic()`**, `ENGAGING` branch. This collapses the old nested validity checks into one:
```gdscript
		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				parent.move_to_target(target.position)
			else:
				_set_state(State.IDLE)
```

**`_get_transition()`**, replaced in full. The `MOVING` branch's destination-reached logic is unchanged:
```gdscript
func _get_transition():
	match state:
		State.IDLE:
			match active_command_type:
				Commands.HOLD:
					var enemy_in_range = parent.targeting.closest_enemy_within_range()
					if enemy_in_range != null and parent.stats.can_attack:
						parent.targeting.set_target(enemy_in_range)
						_set_state(State.ATTACKING)
				Commands.ATTACK_MOVE, Commands.PATROL:
					var enemy = parent.targeting.best_enemy()
					if enemy != null and parent.stats.can_attack:
						parent.targeting.set_target(enemy)
						_set_state(State.ENGAGING)
					else:
						parent.recalculate_path()
						_set_state(State.MOVING)
				Commands.NONE:
					var enemy = parent.targeting.best_enemy()
					if enemy != null and parent.stats.can_attack:
						parent.targeting.set_target(enemy)
						_set_state(State.ENGAGING)

		State.MOVING:
			var enemy = parent.targeting.best_enemy() if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) else null
			if enemy != null and parent.stats.can_attack:
				parent.targeting.set_target(enemy)
				_set_state(State.ENGAGING)
			elif parent.position.distance_to(parent.movement_target) < parent.target_max:
				if active_command_type == Commands.PATROL:
					var temp_movement_target = parent.movement_target
					parent.set_movement_target(parent.previous_movement_target)
					parent.set_previous_movement_target(temp_movement_target)
					# Technically we're issuing a new movement command,
					# So set the state to be moving so the sprite updates.
					_set_state(State.MOVING)
				else:
					parent.movement_target = parent.position
					_set_state(State.IDLE)
					active_command_type = Commands.NONE
					# Send a signal that the command has completed.
					command_completed.emit()

		State.ENGAGING:
			var target = parent.targeting.get_target()
			if target == null:
				_set_state(State.IDLE)
			elif target.is_dying():
				_set_state(State.IDLE)
				parent.targeting.clear_target()
			else:
				var enemy_in_range = parent.targeting.closest_enemy_within_range()
				if enemy_in_range != null:
					parent.targeting.set_target(enemy_in_range)
					_set_state(State.ATTACKING)
				else:
					# NOTE: Once explicit right-click attack orders exist, skip this
					# for them so a player-chosen target sticks.
					parent.targeting.reconsider_target()

		State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null and target.is_dying():
				_set_state(State.IDLE)
				parent.targeting.clear_target()

		State.DYING:
			pass
```

**`set_dying_state()`**, second line:
```gdscript
	_set_state(State.DYING)
	parent.targeting.clear_target()
```

**`_on_AnimationPlayer_animation_finished()`**, `ATTACKING` branch:
```gdscript
		State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null and target.is_alive():
				if parent.targeting.target_within_range():
					_set_state(State.ATTACKING)
				else:
					_set_state(State.ENGAGING)
			else:
				_set_state(State.IDLE)
```

### 2f. `src/units/AnimationController.gd`

**`_physics_process()`**, `ENGAGING` branch:
```gdscript
		parent.state_machine.State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				_update_directional_facing(target.position, "Walking")
```

**`_on_state_changed()`**, `ENGAGING` branch. Only the `if`/`else` that picks `direction_degree` changes:
```gdscript
		parent.state_machine.State.ENGAGING:
			var target = parent.targeting.get_target()
			if target != null:
				direction_degree = animation_handler.determine_direction(parent.position, target.position)
			else:
				# We SHOULDN'T hit the case of not having a valid attack target, but just in case.
				direction_degree = animation_handler.determine_direction(parent.position, parent.movement_target)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Walking")
```

**`_on_state_changed()`**, `ATTACKING` branch:
```gdscript
		parent.state_machine.State.ATTACKING:
			var target = parent.targeting.get_target()
			if target != null:
				direction_degree = animation_handler.determine_direction(parent.position, target.position)
			else:
				# We SHOULDN'T hit the case of not having a valid attack target, but just in case.
				direction_degree = animation_handler.determine_direction(parent.position, parent.movement_target)
			if abs(direction_degree) > 90:
				parent.sprite.flip_h = true
			elif abs(direction_degree) <= 90:
				parent.sprite.flip_h = false
			animation_handler.play_directional_animation(direction_degree, parent.animation_player, "Attacking")
```

### 2g. `src/globals/SaveLoadManager.gd`

**Load**, the attackers loop:
```gdscript
			for attacker in parameters.attackers:
				attacker.targeting.set_target(unit_instance)
```
This is safe at that point: every unit has already been `add_child`-ed in the earlier loop, so both sides' components are ready.

**Save**, in `save_units()`:
```gdscript
		var current_target = unit.targeting.get_target()
		if current_target != null:
			unit_data_copy.attack_target_index = index_by_instance_id[current_target.get_instance_id()]
		else:
			unit_data_copy.attack_target_index = null
```

**Keep the save field named `attack_target_index`.** Renaming it would break existing save files.

### 2h. Check before committing
- [ ] `grep -rn "attack_target\b\|attackers_count\|has_valid_attack_target\|best_enemy_target\|closest_enemy" src ui maps` only hits `TargetingComponent.gd`, plus `targeting.closest_enemy...` calls. `attack_target_index` in `SaveLoadManager.gd` is expected.
- [ ] 200v200 melee looks the same as before the refactor: back ranks spread along the line and curl around the ends.
- [ ] **`attackers_count` sanity check** (from Part 10 of the profiling doc):
  - Temporarily `print(targeting.attackers_count)` on one unit in a 1v3 fight.
  - It should read 3 while all three attack it, and drop as they die or get new orders.
  - It should never go negative.
  - Remove the print afterwards.
- [ ] HOLD units still attack an enemy that walks into range.
- [ ] Units face their target while engaging and attacking (AnimationController).
- [ ] Save mid-fight → Load: units resume attacking the same targets.
- [ ] Restart after Load, and Exit to Main Menu → new game: no errors in the Debugger tab.

---

## Out of scope (note for later)

- **Ranged units:**
  - Give `TargetingComponent` a way to skip the melee slot penalty: an `@export var uses_melee_slots := true`, or a subclass.
  - Build it when ranged units are actually being made, not now.
- **Save/load of `possible_targets`:** the vision scan rebuilds this list within 0.2 s of loading, so saving it is probably unnecessary. Dropping it is a save-format change, so it belongs in its own PR.
- **Steering component:** revisit only if steering keeps growing (e.g. if RVO avoidance is added).

---

## Appendix A: `Unit.gd` after both steps

For checking your result against. It assumes the wrap-up cleanup is done; nothing outside what Steps 1 and 2 describe has changed.

```gdscript
extends CharacterBody2D

class_name Unit

# We may need to add a multiplayer syncrhonizer to unit, and add a bunch of variables.
var unit_owner
# TODO: Replace 'player_id', 'unit_color' and 'valid_commanders' with the 
#       appropriate unit_owner values. 'valid_commanders' could be replaced with 'team'.
@export var player_id := 0
@export var valid_commanders := []
@export var stats: UnitData

var selected = false
var movement_target = Vector2.ZERO
var previous_movement_target = Vector2.ZERO
var target_max = 6.0 # How far away we stop from the target
var previous_distance_to_target
const movement_threshold = 0.5 # How much movement we need to do to determine if we're making progress.
var movement_group = {}

# Combat Parameters
var attack_range
var damage
var movement_speed: float
var score_bounty
var last_attacker_team
var bounty_claimed := false

# Helper variable that helps with load games.
var load_state

@onready var stop_timer = $StopTimer
@onready var movement_command_timer = $MovementCommandTimer
@onready var sprite = $Sprite2D
@onready var animation_player = $AnimationPlayer
@onready var state_machine = $UnitStateMachine
@onready var animation_controller = $AnimationController
@onready var health_component = $HealthComponent
@onready var collision_shape = $CollisionShape2D
@onready var navigation_agent = $NavigationAgent2D
@onready var rays = $Rays
@onready var ray_front = $Rays/RayFront
@onready var multiplayer_synchronizer = $MultiplayerSynchronizer
@onready var vision = $VisionComponent
@onready var targeting = $TargetingComponent
var active_commander

# --- Melee sidestepping ---
# Moving less than this fraction of the intended step...
const BLOCKED_PROGRESS_RATIO := 0.25
# ...for this many seconds counts as blocked.
const BLOCKED_TIME_LIMIT := 0.2
# How long a blocked unit sidesteps before heading straight for its target again.
const SIDESTEP_TIME := 0.5
# How far to look for allies when picking which way to sidestep.
const SIDESTEP_SCAN_RADIUS := 96.0
# How much of a sidestep still presses toward the target (0 = purely sideways).
const SIDESTEP_FORWARD_BIAS := 0.25

var _blocked_time := 0.0
var _sidestep_time_left := 0.0
var _sidestep_side := 1.0

func _ready() -> void:
	$MultiplayerSynchronizer.set_multiplayer_authority(1)
	# Failsafe to ensure that unit doesn't automatically go to [0, 0]
	movement_target = position
	previous_movement_target = position
	
	_initialize_stats()
	
	# Connect the Animation Controller to the State Machine.
	state_machine.state_changed.connect(animation_controller._on_state_changed)

func _initialize_stats():
	movement_speed = stats.movement_speed
	attack_range = stats.attack_range
	damage = stats.damage
	score_bounty = stats.score_bounty
	health_component.initialize_healthbar(stats.max_health)
	vision.initialize(stats.vision_range)

func set_load_state(unit_state):
	load_state = unit_state

func load_movement_target(loaded_movement_target):
	movement_target = loaded_movement_target
	if movement_target != null:
		recalculate_path()

func load_data(unit_data):
	# NOTE: Does not set the position.
	player_id = unit_data.player_id
	valid_commanders = unit_data.valid_commanders
	selected = unit_data.selected

	previous_movement_target = unit_data.previous_movement_target
	last_attacker_team = unit_data.last_attacker_team
	bounty_claimed = unit_data.bounty_claimed
	active_commander = unit_data.active_commander
	
	health_component.value = unit_data.current_health
	
	state_machine.active_command_type = unit_data.active_command_type
	state_machine.active_command = unit_data.active_command
	for command_dict in unit_data.command_queue:
		state_machine.command_queue.append(command_dict)

func _apply_color_from_owner():
	var color_option = PlayerColorRegistry.get_option(unit_owner.player_color)
	if color_option != null:
		material = color_option.material

func _process(_delta: float) -> void:
	is_alive()

func set_unit_owner(player_node):
	unit_owner = player_node
	_apply_color_from_owner()

func add_valid_commander(player_id_int: int) -> void:
	if player_id_int not in valid_commanders:
		valid_commanders.append(player_id_int)

func select():
	selected = true
	$Selected.visible = true
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 2
	
func deselect():
	selected = false
	# We could issue a patrol command and then left click, I don't know if we want to set this
	# to null.
	# active_commander = null
	$Selected.visible = false
	# I am unsure if I'll commit to this.
	$Sprite2D.z_index = 0

# Not to be confused with "move_along_path", "move_to_target" is for moving
# toward targets to attack.
func move_to_target(target_position: Vector2):
	var delta := get_physics_process_delta_time()
	var to_target := position.direction_to(target_position)
	if _sidestep_time_left > 0.0:
		_sidestep_time_left -= delta
		var sideways := to_target.orthogonal() * _sidestep_side
		velocity = (sideways + to_target * SIDESTEP_FORWARD_BIAS).normalized() * movement_speed
	else:
		velocity = to_target * movement_speed
	var start_position := position
	_move_with_avoidance()
	_update_blocked(start_position, delta, to_target)

func _update_blocked(start_position: Vector2, delta: float, to_target: Vector2) -> void:
	var intended_step := movement_speed * delta
	if position.distance_to(start_position) >= intended_step * BLOCKED_PROGRESS_RATIO:
		_blocked_time = 0.0
		return
	_blocked_time += delta
	if _blocked_time < BLOCKED_TIME_LIMIT:
		return
	_blocked_time = 0.0
	if _sidestep_time_left > 0.0:
		# Blocked while already sidestepping: that way is closed too, try the other.
		_sidestep_side = -_sidestep_side
	else:
		_sidestep_side = _less_crowded_side(to_target)
	_sidestep_time_left = SIDESTEP_TIME

# Returns the sidestep direction (+1 or -1 along to_target.orthogonal())
# with fewer nearby allies, i.e. the way around the end of our own line.
func _less_crowded_side(to_target: Vector2) -> float:
	var sideways := to_target.orthogonal()
	var radius_squared := SIDESTEP_SCAN_RADIUS * SIDESTEP_SCAN_RADIUS
	var balance := 0
	for unit in vision.units_in_vision_range:
		if not is_instance_valid(unit) or unit.unit_owner != unit_owner:
			continue
		var offset: Vector2 = unit.position - position
		if offset.length_squared() > radius_squared:
			continue
		balance += 1 if sideways.dot(offset) > 0.0 else -1
	if balance == 0:
		return 1.0 if randf() < 0.5 else -1.0
	return -1.0 if balance > 0 else 1.0

func move_along_path():
	if !navigation_agent.is_navigation_finished():
		var next_path_position = navigation_agent.get_next_path_position()
		velocity = position.direction_to(next_path_position) * movement_speed
		_move_with_avoidance()
		_check_for_colliders_reaching_target()
		_check_for_movement_progress()

func _check_for_movement_progress():
	if (state_machine.state == state_machine.State.MOVING or 
		state_machine.state == state_machine.State.ENGAGING):
		if movement_command_timer.is_stopped(): 
			previous_distance_to_target = position.distance_to(movement_target)
			movement_command_timer.start()

func _check_for_colliders_reaching_target():
	# TODO: Change this to be compatible with shift commands.
	if not stop_timer.is_stopped():
		return
	# Only units already near the destination can give up on contact, so units
	# still marching skip the collision scan entirely.
	if position.distance_to(movement_target) >= target_max * 4.0:
		return
	for i in get_slide_collision_count():
		var collider = get_slide_collision(i).get_collider()
		if collider != null and movement_group.has(collider.get_instance_id()):
			if collider._has_reached_target():
				stop_timer.start()
				return

func _has_reached_target() -> bool:
	return (position.distance_to(movement_target) < target_max)

func set_movement_target(target):
	# Don't want units 'giving up' while they're still moving to their target.
	stop_timer.stop()
	# This might need to be changed so that we look at the "movement queue" instead, and 
	# when a unit in that group reaches the destination, then we're good. 
	# NOTE: This might need to be changed, I don't know how well this will play with the 
	#		Patrol command
	# NOTE: We'll probably add flocking behaviour here?
	movement_group = active_commander.get_movement_group()
	navigation_agent.target_position = target
	movement_target = target

func set_previous_movement_target(target):
	previous_movement_target = target

func _move_with_avoidance():
	rays.rotation = velocity.angle()
	if _obstacle_ahead():
		var viable_ray = _get_viable_ray()
		if viable_ray:
			velocity = Vector2.RIGHT.rotated(rays.rotation + viable_ray.rotation) * movement_speed
	move_and_slide()

func recalculate_path():
	navigation_agent.target_position = movement_target

func is_alive() -> bool:
	# Checks if the unit is alive, and if not, kills them.
	if health_component.value <= 0:
		if not is_dying() and is_multiplayer_authority():
			state_machine.set_dying_state.rpc()
			# Give the Game Manager the score bounty so that it can pass it off.
			if last_attacker_team != null and bounty_claimed != true:
				GameManager.sync_score_bounty.rpc(last_attacker_team, score_bounty)
				bounty_claimed = true
		return false
	else:
		return true

func _obstacle_ahead() -> bool:
	ray_front.force_raycast_update()
	return ray_front.is_colliding()
	
func _get_viable_ray() -> RayCast2D:
	for ray in rays.get_children():
		ray.force_raycast_update()
		if !ray.is_colliding():
			return ray
	return null

func is_dying() -> bool:
	return state_machine.state == state_machine.State.DYING

func set_last_attacker_team(enemy_player_team):
	last_attacker_team = enemy_player_team

func deal_damage() -> void:
	# NOTE: Damage is dealt via Method Track in the AnimationPlayer.
	# Every peer plays the attack animation, but only the host applies damage,
	# the same way only the host declares deaths.
	if not is_multiplayer_authority():
		return
	var target = targeting.get_target()
	if target != null:
		target.set_last_attacker_team(unit_owner.team if unit_owner else null)
		target.health_component.receive_damage.rpc(damage)
```
