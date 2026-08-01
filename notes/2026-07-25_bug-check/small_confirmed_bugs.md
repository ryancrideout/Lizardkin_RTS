# Small Confirmed Bugs — Actionable Fixes (2026-07-25)

**Status:** Not urgent, not blocking Command Card UI or Minimap work. Captured here because they came out of a general "anything egregiously bad in the codebase" health check, each is small and self-contained, and the developer wanted them written up rather than left as scattered memory notes. Fix whenever convenient — no particular order required, none depend on each other.

**Relates to:** `[[known_bugs_and_debt]]` memory (all three originate from findings already tracked there; this doc is the promoted, fix-ready version of the three that are genuinely small enough to knock out on their own, as opposed to the multiplayer-authority and NavigationServer-at-scale items which are correctly deferred to Phase 8 / a future profiling pass).

---

## Bug 1 — Save/load unit identity uses position as a key, not a stable ID

**Where:** `src/globals/SaveLoadManager.gd`, both `save_unit_data()` (save) and `load_game()` (load).

**The problem:** `unit_data_copy.position = unit.position` (`SaveLoadManager.gd:203`) and `unit_parameters[unit.position] = {...}` (`SaveLoadManager.gd:117`) use a unit's `Vector2` position as its identity key for resolving `attack_target`/`possible_targets` cross-references between units in the same save file. Two units occupying the same pixel at save time — increasingly likely as battles get denser, exactly the scenario the stress-test map is built to exercise — silently corrupts which unit is whose attack target on load, with no error raised.

**Why this is worth fixing on its own, not just noting:** unlike most of the debt in this codebase, this isn't a behavior bug in game logic — it's a wrong *identity model* baked into the save file format itself. Every additional feature that touches save/load makes it more entrenched. The fix is small and fully contained to this one file plus its one caller, though — not a save/load system rework.

**The fix — use each unit's index within the save batch as its identity, instead of position.** This mirrors the load side's existing two-phase discipline (build a lookup, then resolve cross-references) but applies it to the save side too, and swaps `Vector2` position for a plain integer index that can never collide.

First, update the `unit_data` template dictionary — `attack_target_position`/`possible_targets` become `attack_target_index`/`possible_target_indices`:

```gdscript
# SaveLoadManager.gd — unit_data template
var unit_data: Dictionary = {
	"unit_file_location": null,
	"player_id": 0,
	"valid_commanders": [],
	"selected": false,
	"movement_target": null,
	"previous_movement_target": null,
	"attack_target_index": null,
	"last_attacker_team": null,
	"bounty_claimed": false,
	"possible_target_indices": null,
	"active_commander": null,
	"current_health": 0,
	"state": null,
	"active_command_type": null,
	"active_command": null,
	"command_queue": [],
	"position": Vector2.ZERO,
}
```

Replace `save_unit_data(unit)` (which saved one unit at a time with no visibility into the others) with a batch `save_units(units: Array)` that assigns every unit's index up front before resolving any cross-references:

```gdscript
# SaveLoadManager.gd — replaces save_unit_data()
func save_units(units: Array) -> void:
	# Pass 1: assign every unit a stable index (its position in this save's Units list)
	# before resolving any cross-references, so attack_target/possible_targets can look
	# up an index regardless of which unit gets processed first.
	var index_by_instance_id: Dictionary = {}
	for i in units.size():
		index_by_instance_id[units[i].get_instance_id()] = i

	for unit in units:
		var unit_data_copy = unit_data.duplicate()
		unit_data_copy.possible_target_indices = []

		unit_data_copy.unit_file_location = unit.scene_file_path
		unit_data_copy.position = unit.position
		unit_data_copy.player_id = unit.player_id
		unit_data_copy.valid_commanders = unit.valid_commanders
		unit_data_copy.selected = unit.selected
		unit_data_copy.movement_target = unit.movement_target
		unit_data_copy.previous_movement_target = unit.previous_movement_target
		unit_data_copy.last_attacker_team = unit.last_attacker_team
		unit_data_copy.bounty_claimed = unit.bounty_claimed

		if unit.attack_target and is_instance_valid(unit.attack_target.get_ref()):
			unit_data_copy.attack_target_index = index_by_instance_id[unit.attack_target.get_ref().get_instance_id()]
		else:
			unit_data_copy.attack_target_index = null

		for target in unit.possible_targets:
			if is_instance_valid(target):
				unit_data_copy.possible_target_indices.append(index_by_instance_id[target.get_instance_id()])

		if unit.active_commander != null:
			unit_data_copy.active_commander = unit.active_commander.player_id
		else:
			unit_data_copy.active_commander = null

		unit_data_copy.current_health = unit.health_component.value
		unit_data_copy.state = unit.state_machine.state
		unit_data_copy.active_command_type = unit.state_machine.active_command_type

		if unit.state_machine.active_command != null:
			unit_data_copy.active_command = unit.state_machine.active_command
		else:
			unit_data_copy.active_command = null

		for command_dict in unit.state_machine.command_queue:
			unit_data_copy.command_queue.append(command_dict)

		contents_to_save.Units.append(unit_data_copy)
```

Update the one caller, `PauseMenu.gd._on_save_game_pressed()`, to collect units into an array and call `save_units()` once instead of `save_unit_data()` per unit:

```gdscript
# PauseMenu.gd
func _on_save_game_pressed() -> void:
	var units_to_save: Array = []
	for root_scene in get_tree().root.get_children():
		# I think we have to figure this out before players.
		if root_scene.name == "GameManager":
			SaveLoadManager.save_game_manager_data()

		if root_scene.is_in_group("Game"):
			# Iterate over the game scenes
			for child in root_scene.get_children():
				if child.is_in_group("TileMap"):
					SaveLoadManager.save_tilemap_location(child.scene_file_path)

				if child.is_in_group("Player"):
					SaveLoadManager.save_player_data(child)

				if child.is_in_group("Unit"):
					units_to_save.append(child)

	SaveLoadManager.save_units(units_to_save)
	SaveLoadManager.save_game()
```

Finally, update `load_game()` to key `unit_parameters` by the same index instead of position:

```gdscript
# SaveLoadManager.gd — load_game(), the unit-instantiation section
# (everything above and below this section is unchanged)

		# Instantiate the units
		var unit_parameters = {}
		for i in save_data.Units.size():
			var unit = save_data.Units[i]
			var UnitScene = load(unit.unit_file_location)
			var unit_object = UnitScene.instantiate()
			unit_object.add_to_group("Unit")
			unit_object.set_position(unit.position)
			unit_object.set_load_state(unit.state)
			base_map.add_child(unit_object)
			unit_object.load_movement_target(unit.movement_target)
			unit_object.load_data(unit)
			# Prep variables to set unit attackers. Keyed by save-time index — stable
			# and collision-free, unlike the old position-based key.
			unit_parameters[i] = {
				"attackers" = [],
				"unit_object" = unit_object,
				"possible_target_indices" = unit.possible_target_indices,
			}

		# Set the attackers for the units
		for i in save_data.Units.size():
			var unit = save_data.Units[i]
			if unit.attack_target_index != null:
				var attacking_unit = unit_parameters[i].unit_object
				unit_parameters[unit.attack_target_index].attackers.append(attacking_unit)

		# Set the attack_target parameter and possible_targets for units
		for key in unit_parameters.keys():
			var parameters = unit_parameters[key]
			var unit_instance = parameters.unit_object
			for attacker in parameters.attackers:
				attacker.set_attack_target(unit_instance)
			# Add the units in the possible targets
			for target_index in parameters.possible_target_indices:
				unit_instance.possible_targets.append(unit_parameters[target_index].unit_object)

		base_map.instantiate_units()
```

**Compatibility note:** this changes the save file's field names (`attack_target_position`→`attack_target_index`, `possible_targets`→`possible_target_indices`) and what they contain (position vectors → integer indices). Any existing `.json` save files from before this fix won't load correctly against the new field names — fine for a pre-release solo project with no real save-compatibility promise yet, but worth knowing if a save file is sitting around that matters to you.

---

## Bug 2 — `MouseDetection` and `VisionRange` share a collision layer, dropping units from large box-selections

**Where:** `src/units/Unit.tscn` (`MouseDetection`/`VisionRange` node definitions) and `src/player/Player.gd`'s `_query_units_in_rectangle()`.

**The problem:** confirmed directly in `Unit.tscn` — neither `MouseDetection` (line 38) nor `VisionRange` (line 56) has an explicit `collision_layer` override, so both default to Godot's layer 1. `_query_units_in_rectangle()` sets no `collision_mask` on its query (`Player.gd:169-190`), so `intersect_shape()` matches every `Area2D` on layer 1 — both the `MouseDetection` shapes you actually want, and every unit's 100px-radius `VisionRange` circle, which you don't. `intersect_shape()`'s result buffer is capped at 255 (already raised from Godot's default 32), and gives no ordering guarantee — box-selecting ~200 units means competing for that buffer against up to 400+ combined hits, and once it overflows, a random subset of real `MouseDetection` hits gets silently dropped from the selection.

**The fix — give `MouseDetection` its own dedicated collision layer, and scope the query to just that layer.** `RayCast2D` avoidance already uses layer 2 (`Rays/*.gd`'s `collision_mask = 2`, matching `UnitStateMachine.gd`'s `set_collision_layer_value(2, ...)` toggling the `Unit` body itself) — use layer 3 (bitmask value `4`) for `MouseDetection` to avoid colliding with that:

```
# Unit.tscn — MouseDetection node
[node name="MouseDetection" type="Area2D" parent="." unique_id=589154964]
collision_layer = 4
collision_mask = 0
```

```gdscript
# Player.gd — _query_units_in_rectangle(), one added line
func _query_units_in_rectangle(rectangle_end, rectangle_start) -> Array[NodePath]:
	# Extents means distance from the middle of the rectangle.
	selection_rectangle.extents = abs(rectangle_end - rectangle_start) / 2
	# Look at our 2D world.
	var space = get_world_2d().direct_space_state
	# Query the world state about the physics we may be interested in.
	var query = PhysicsShapeQueryParameters2D.new()
	# Specifically look at the world in the area of our selection rectangle.
	query.set_shape(selection_rectangle)
	query.transform = Transform2D(0, (rectangle_end + rectangle_start) / 2)
	# Make it so we grab areas and not characters.
	query.collide_with_bodies = false
	query.collide_with_areas = true
	# Scope the query to MouseDetection's own dedicated layer (3, bitmask value 4) so
	# VisionRange's overlapping Area2Ds never compete for the same intersect_shape()
	# result buffer.
	query.collision_mask = 4
	# Any collision shapes in this area are "selected"
	var selected_areas := space.intersect_shape(query, 255)
	var paths: Array[NodePath] = []
	for area in selected_areas:
		if area.collider.name == "MouseDetection":
			# Select unit only if the player is a valid commander.
			if area.collider.get_parent().valid_commanders.has(player_id):
				paths.append(area.collider.get_parent().get_path())
	return paths
```

`collision_mask = 0` on `MouseDetection` is set explicitly since it doesn't need to detect anything itself — only the selection query detects it, it doesn't emit its own `area_entered`/`body_entered` signals — but it's good hygiene to make that explicit rather than leaving it at whatever the default happens to be.

---

## Bug 3 — `UnitStateMachine`'s `MOVING` state can transition twice in one tick

**Where:** `src/units/UnitStateMachine.gd`, `_get_transition()`'s `State.MOVING` branch (currently lines 120-137).

**The problem, confirmed still live by reading the current code:** the branch is two independent top-level `if` blocks, not `if`/`elif`. If a unit on Attack-Move or Patrol spots an enemy *and* reaches its destination on the same physics tick, the first `if` fires and sets state to `ENGAGING` — then the second `if`, unconditional and unaware the state just changed, immediately fires too (distance-to-target check passes), overriding straight back to `IDLE` (or re-triggering `MOVING` for a Patrol reversal) one line later. Net effect: the unit briefly "sees" the enemy and then ignores it, snapping back to idle/patrol-reverse instead of engaging.

**Why the previous fix attempt (commit `7ecde6e`) was reverted, so the next attempt doesn't repeat it:** it attached `elif` to the *outer* command-type check instead of the enemy-spotted check specifically, which caused Attack-Move/Patrol units to permanently skip the destination-reached branch — they'd never go idle or reverse patrol direction regardless of whether they'd actually seen an enemy that tick. The fix needs the `elif` attached to the *first* `if` (the enemy-check), not wrapped around the whole thing.

**The fix — one keyword change, `if` → `elif` on the destination check:**

```gdscript
# UnitStateMachine.gd — _get_transition(), State.MOVING branch
State.MOVING:
	if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) and parent.closest_enemy() != null:
		parent.attack_target = weakref(parent.closest_enemy())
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
```

Everything inside the branch is unchanged — only the second `if` becomes `elif`, correctly attached to the enemy-spotted check right above it rather than to the outer command-type match.
