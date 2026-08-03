# Small Confirmed Bugs — Actionable Fixes (2026-07-25)

**Status:** Not urgent, not blocking Command Card UI or Minimap work. Captured here because they came out of a general "anything egregiously bad in the codebase" health check, each is small and self-contained, and the developer wanted them written up rather than left as scattered memory notes. Fix whenever convenient — no particular order required, none depend on each other, **except Bug 5, which depends on Bug 4's fix landing first** (called out again there).

**Relates to:** `[[known_bugs_and_debt]]` memory (all three originate from findings already tracked there; this doc is the promoted, fix-ready version of the three that are genuinely small enough to knock out on their own, as opposed to the multiplayer-authority and NavigationServer-at-scale items which are correctly deferred to Phase 8 / a future profiling pass).

**Bugs 4-7 added 2026-08-01**, from a follow-up session on the Fog of War implementation (`notes/2026-07-31_fog-of-war/fog_of_war_implementation.md`) plus two things the developer asked about directly: whether the Command Card UI hides when the Options menu is opened mid-game, and a vaguely-recalled "ScoreManager previously freed"-type error around starting/exiting/restarting games. Both were confirmed real by reading the current code, not guessed at.

**Bug 8 added 2026-08-01**, from a second follow-up session on the same Fog of War work, this time on a death-animation-gets-cut-short bug the developer noticed in play. Unlike Bugs 1-7, this one is **deliberately left unfixed** — it's deferred architectural debt with a documented case for waiting, not a fix-ready item.

**Bug 9 added 2026-08-02**, from actually wiring in Bug 7's fix — it crashed the game on launch, exposing a gap in Bug 7's own design.

**Bugs 10-11 added 2026-08-02**, from a follow-up playtest session testing Bugs 1-9's fixes. Bug 10 is a "previously freed" restart crash the developer hit directly; Bug 11 started as a question ("is it safe to save mid-death-animation?") prompted by a log error the developer noticed but that didn't visibly break anything that session — traced to confirm whether it was cosmetic or load-bearing.

**Bug 12 added 2026-08-02**, found by the developer immediately after applying Bug 10's fix: Load a save, then hit Restart, and no units spawn for the player (Fresh Start → Restart still works fine). This is Bug 10's fix *unmasking* a second, deeper bug rather than introducing one — before Bug 10 was fixed, Restart-after-Load crashed before this could ever be seen.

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

**Correction added 2026-08-02, from a sanity-check pass after implementing this fix:** the redesign itself (position → index identity) was implemented correctly, but two spots in the actual code still used the old `possible_targets` field name instead of `possible_target_indices`, left over from before the rename — confirmed by reading the current file, not just re-checking the diff above.

1. `SaveLoadManager.gd:299`, inside `save_units()`:
```gdscript
unit_data_copy.possible_targets = []
```
should be:
```gdscript
unit_data_copy.possible_target_indices = []
```
As written, `possible_target_indices` was left at its template default of `null`, so `unit_data_copy.possible_target_indices.append(...)` a few lines below (the `for target in unit.possible_targets:` loop) called `.append()` on `null` — a crash on save the moment any unit being saved has something in its `possible_targets` (i.e. almost any unit with something in vision range).

2. `SaveLoadManager.gd:162`, inside `load_game()`:
```gdscript
unit_parameters[i] = {
	"attackers" = [],
	"unit_object" = unit_object,
	"possible_targets" = unit.possible_target_indices,
}
```
the dict key should be `"possible_target_indices"`, not `"possible_targets"`:
```gdscript
unit_parameters[i] = {
	"attackers" = [],
	"unit_object" = unit_object,
	"possible_target_indices" = unit.possible_target_indices,
}
```
As written, the later read at `SaveLoadManager.gd:179` (`for target_index in parameters.possible_target_indices:`) resolves to `null`, since `possible_target_indices` was never actually a key in this dict — `for ... in null:` crashes on load, unconditionally, every time.

Both are single-token fixes; nothing else about the original design changes.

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

**Correction added 2026-08-02, from a sanity-check pass after implementing this fix:** this fix's own `Unit.tscn` change turned out to target the wrong file, and the `collision_mask = 4` value turned out to be wrong for the codebase's real current state as a result — confirmed by testing in-game (`4` selected nothing, `3` worked) and then tracing why.

**Root cause:** `src/units/Unit.tscn` (edited above) is an orphaned template — nothing in the game actually instances it. The real units are `src/units/lizardkin/Lizardkin.tscn` and `src/units/deathknight/Deathknight.tscn`, which are independent scene files (not Godot-inherited from `Unit.tscn`) with their own hand-duplicated `MouseDetection` node, already set to `collision_layer = 2` in both files — not `4`. So `query.collision_mask = 4` (binary `100`, layer 3) against a real `MouseDetection` on layer 2 (binary `010`) matches nothing, which is exactly what testing showed.

**Why `collision_mask = 3` isn't the right fix either, even though it "worked":** `3` is binary `011` — layers 1+2. It matches the real `MouseDetection` (layer 2), but it *also* still matches `VisionRange`, which is never overridden in either real scene and stays on Godot's default layer 1. That means `VisionRange` is still competing for the `intersect_shape()` result buffer under `mask = 3` — the exact overflow problem this bug was written to eliminate. It reads as "fixed" in ordinary testing and would only misbehave again under the original large-box-selection/200+-unit scenario this bug was about.

**The corrected fix, given where things actually live today:** set the query mask to exactly match `MouseDetection`'s real current layer, excluding `VisionRange` entirely. No `.tscn` changes needed — the dead `Unit.tscn` template isn't worth touching, and `Lizardkin.tscn`/`Deathknight.tscn` already have the right `collision_layer` value, just not the layer number originally planned.

```gdscript
# Player.gd — _query_units_in_rectangle(), the query.collision_mask line
# Scoped to MouseDetection's actual current layer (2) on the real unit scenes
# (Lizardkin.tscn/Deathknight.tscn), excluding VisionRange (default layer 1) entirely.
query.collision_mask = 2
```

Checked whether layer 2 is otherwise crowded, since it's also used by ray-avoidance/body-blocking per Bug 8's notes: `collide_with_areas` is only ever set `true` in this one query in the entire codebase, so raycasts won't pick up `MouseDetection` as an obstacle — sharing the layer number with the avoidance system is harmless here, nothing else needs to change.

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

---

## Bug 4 — Multi-team saves silently collapse every team's score/combo data into one team's values

**Where:** `src/globals/SaveLoadManager.gd`, `save_game_manager_data()`, the `for team_id in GameManager.Teams.keys():` loop.

**The problem, confirmed by reading Godot's `Dictionary.duplicate()` semantics against this exact code:** `team_data_copy = team_data.duplicate()` calls `duplicate()` with no argument, which defaults to `deep = false` — a **shallow** duplicate. A shallow duplicate copies top-level keys, but any value that's itself a `Dictionary` (here, `team_data`'s `score_data` sub-dictionary) is copied *by reference*, not cloned. Since `team_data` is a single class-level template reused every iteration of the loop, every `team_data_copy.score_data` produced in that loop is the **same underlying Dictionary object**. The very next lines mutate it in place:

```gdscript
team_data_copy.score_data.combo_time_left = score_manager_object.get_combo_time_left()
team_data_copy.score_data.score = score_manager_object.score
team_data_copy.score_data.combo = score_manager_object.combo
team_data_copy.score_data.team = score_manager_object.team
```

Each team's iteration overwrites the *same* `score_data` object the previous team's `team_data_copy` is already holding a reference to. By the time the loop finishes, `game_manager_data_copy.Teams` contains one entry per team, but every single entry's `score_data` reflects only the **last** team processed. On a single-team (single-player) game this is invisible — there's only one team, so "sharing" a dict with nobody else is harmless. It only shows up the moment a save has 2+ teams, i.e. any multiplayer game — currently the only path that calls `instantiate_teams(2)` (`MultiplayerSetup.gd:54`).

**Why this matters beyond itself:** this is also a prerequisite for Bug 5 below (persisting Fog of War's explored tiles per-team) — adding a new per-team field to `team_data` the same way `score_data` was added would silently inherit this exact bug, so it needs fixing first, not worked around per-field.

**The fix — one-character change, pass `true` for a deep duplicate:**

```gdscript
# SaveLoadManager.gd — save_game_manager_data()
for team_id in GameManager.Teams.keys():
	var team_data_copy = team_data.duplicate(true)
	team_data_copy.team_id = team_id
	...
```

`duplicate(true)` recursively clones nested `Dictionary`/`Array` values instead of sharing references, so each team's `team_data_copy` (and its `score_data`, and — once Bug 5 is implemented — its `explored_cells`) is a fully independent object.

---

## Bug 5 — Fog of War doesn't persist explored tiles across save/load

**Where:** `notes/2026-07-31_fog-of-war/fog_of_war_implementation.md`'s own "Save/load: recommend deferring persistence for v1" section — this promotes that deferred item into an actual fix-ready design, per the developer's own observation: loading a save currently resets fog to fully unexplored, which is a real regression from genre convention (StarCraft/AoE persist previously-seen terrain across a load) rather than a neutral simplification.

**Depends on Bug 4's fix landing first** (`team_data.duplicate(true)`) — the field added below would otherwise silently suffer the identical multi-team data-sharing bug.

**The problem:** `FogOfWar.explored_cells` (a `Dictionary` that only ever grows, keyed by `Vector2i` tile cell) lives purely in memory on each `FogOfWar` node and is never written to `SaveLoadManager.contents_to_save`. A loaded game re-`initialize()`s every player's `FogOfWar` from scratch, starting with an empty `explored_cells` — every previously-explored tile reverts to fully black/unexplored, even though the player already saw it before saving.

**Why this is cheap to add:** the save format (`SaveLoadManager.gd:3`, despite the `.json`-looking filename) is actually Godot's native binary variant format (`FileAccess.store_var()`/`get_var()`), which serializes `Dictionary` keyed by `Vector2i` natively — no string-key conversion or bitset-packing needed, unlike a JSON-backed save would require. And `explored_cells` only grows, so it's a plain per-team blob, not per-unit or per-tick state — a good fit for the same per-team `team_data` structure `score_data` already uses.

**The fix, in three parts:**

1. **`FogOfWar.gd`** — accept optional pre-existing explored cells in `initialize()`, and expose a save-data getter:

```gdscript
# FogOfWar.gd
func initialize(team: int, initial_explored_cells: Dictionary = {}) -> void:
	local_team = team
	grid_size = Vector2i(ceili(GameManager.map_width / TILE_SIZE), ceili(GameManager.map_height / TILE_SIZE))
	explored_cells = initial_explored_cells.duplicate()
	if should_be_visible:
		update_timer.start()
		_on_update_timer_timeout()
```

2. **`SaveLoadManager.gd`** — add `explored_cells: {}` to the `team_data` template (sibling to `score_data`), and populate it in `save_game_manager_data()` from any one valid player on that team (every player on a team computes logically-equivalent `explored_cells` per the fog design's "team-shared vision" model, so any one is representative):

```gdscript
# SaveLoadManager.gd — team_data template
var team_data: Dictionary = {
	"team_id": 0,
	"score_data": {
		"combo_time_left": 0.0,
		"score": 0,
		"combo": 0,
		"team": 0,
	},
	"explored_cells": {},
}
```

```gdscript
# SaveLoadManager.gd — save_game_manager_data(), inside the existing team loop,
# right after the score_data assignments:
for player in GameManager.Teams[team_id].players:
	if is_instance_valid(player):
		team_data_copy.explored_cells = player.fog_of_war.explored_cells.duplicate()
		break
```

3. **`GameManager.gd`** — carry `explored_cells` through `load_data()` alongside `score_data` (uses `.get()` with a default so old save files without this field, or fresh non-loaded games, don't error):

```gdscript
# GameManager.gd — load_data()
func load_data(game_manager_save_data: Dictionary):
	game_type = game_manager_save_data.game_type
	for player in game_manager_save_data.Players:
		Players[Players.size()] = player
	for team in game_manager_save_data.Teams:
		Teams[team.team_id] = {
			"players": [],
			"score_manager": null,
			"score_data": team.score_data,
			"explored_cells": team.get("explored_cells", {}),
		}
```

Then wire it into `BaseMap._initialize_player_cameras()`, reading whatever `GameManager.Teams` happens to hold for that player's team — empty `{}` for a fresh (non-loaded) game, the loaded blob for a loaded one — so no `if GameManager.is_loaded_game:` branch is needed here at all:

```gdscript
# BaseMap.gd — _initialize_player_cameras()
func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
		player_map[player_id].command_card_ui.minimap_panel.set_camera(player_map[player_id].camera)
		var team = player_map[player_id].team
		var saved_explored_cells = GameManager.Teams[team].get("explored_cells", {})
		player_map[player_id].fog_of_war.initialize(team, saved_explored_cells)
		player_map[player_id].command_card_ui.minimap_panel.set_fog_of_war(player_map[player_id].fog_of_war)
```

**Scope check — what this does and doesn't cover:** this persists `explored_cells` only (the "seen at least once" memory). `currently_visible_cells` intentionally isn't saved — it's fully derived from live unit positions and rebuilds within one `UpdateTimer` tick of load, exactly like it does every other tick during normal play. That's correct, not a gap: only the "memory" half of fog needs persistence: the "what can I see right now" half is supposed to be always-live.

---

## Bug 6 — Command Card UI (and its Minimap) stay visible when the Options menu is opened mid-game

**Where:** `ui/PauseMenu.gd`'s `_on_options_pressed()` and `ui/OptionsScreen.gd`'s `_on_DoneButton_pressed()`.

**The problem, confirmed by reading the code:** `_on_options_pressed()` explicitly hides the Score HUD before showing the Options screen (`GameManager.hide_player_score_huds()`) and explicitly reveals it again on `_on_DoneButton_pressed()` (`GameManager.reveal_player_score_huds()`) — but there is no equivalent call for `CommandCardUI` (which also houses the Minimap, per `ui/CommandCardUI.gd:5`'s `minimap_panel`). The Options screen is added as a new top-level child of `get_tree().root`, layered over the game scene rather than replacing it, so the Command Card (and Minimap) stays fully visible and interactive-looking behind/around the Options panel the entire time it's open — exactly the developer's suspicion.

**Why the fix is a direct copy of the existing Score HUD pattern, not new plumbing:** `GameManager.gd` already has `hide_player_score_huds()`/`reveal_player_score_huds()`, which iterate every team's players and toggle each `score_hud`'s own top-level `.visible` (not the separate authority-gating `should_be_visible`/`set_should_be_visible()` mechanism, which is a different, permanent flag set once at `Player._ready()` based on multiplayer authority and is left untouched here). `CommandCardUI` extends `Control` and already has that same `should_be_visible` field (`ui/CommandCardUI.gd:12`) from the fog-of-war work, so the identical two-function pattern drops in unchanged, just swapping which node's `.visible` gets toggled:

```gdscript
# GameManager.gd — alongside hide_player_score_huds()/reveal_player_score_huds()
func hide_player_command_card_uis():
	for team_key in Teams:
		for player in Teams[team_key].players:
			# Safety net in case we exit a game and then go to menus.
			if is_instance_valid(player):
				player.command_card_ui.visible = false

func reveal_player_command_card_uis():
	for team_key in Teams:
		for player in Teams[team_key].players:
			# Safety net in case we exit a game and then go to menus.
			if is_instance_valid(player):
				if player.command_card_ui.should_be_visible:
					player.command_card_ui.visible = true
```

```gdscript
# PauseMenu.gd — _on_options_pressed(), one added line
func _on_options_pressed() -> void:
	...
	get_tree().root.add_child(options_screen)
	get_tree().set_current_scene(options_screen)
	_hide_menu()
	GameManager.hide_player_score_huds()
	GameManager.hide_player_command_card_uis()
```

```gdscript
# OptionsScreen.gd — _on_DoneButton_pressed(), one added line
func _on_DoneButton_pressed() -> void:
	...
	get_tree().set_current_scene(previous_scene)
	GameManager.reveal_player_score_huds()
	GameManager.reveal_player_command_card_uis()
	present_scene.queue_free()
```

**Why `reveal_player_command_card_uis()` guards on `should_be_visible` before restoring `.visible`, mirroring the Score HUD version exactly:** this is what keeps a remote player's Command Card UI (whose `should_be_visible` is permanently `false`, set at `Player._ready()` for non-authoritative peers) from accidentally being flipped visible again — only the local player's, whose `should_be_visible` is `true`, actually gets re-shown. No change needed inside `CommandCardUI.gd` itself for this fix — its existing `should_be_visible` field already does the job.

---

## Bug 7 — `GameManager.Teams` is never reset between games, causing stale/freed Player references to leak into score/combo iteration (likely source of the suspected "ScoreManager previously freed" error)

**Where:** `maps/templates/BaseMap.gd`'s `_instantiate_players()`, `src/globals/GameManager.gd`'s `instantiate_teams()`/`clear_data()`, and every path that starts a fresh (non-loaded) game: `ui/MapSetup.gd:_on_start_button_pressed()` (Single Player), `ui/MultiplayerSetup.gd:start_game()` (Multiplayer), and — this is the one most likely to actually get hit in normal play — `ui/PauseMenu.gd:_on_restart_pressed()` (`get_tree().reload_current_scene()`).

**The problem, confirmed by reading the full call chain:** `GameManager.clear_data()` exists specifically to reset `Teams`/`Players` and free old `ScoreManager` nodes between games, but the only place that ever calls it is `SaveLoadManager.load_game()` (`SaveLoadManager.gd:89`) — right before loading a save. **No path that starts a fresh game ever calls it.** Concretely:

1. `instantiate_teams(number_of_teams)` assigns new teams via `Teams[Teams.size()]` — this only lands at key `0` if `Teams` is already empty. If a previous game's `Teams` entry (e.g. `Teams[0]`) is still sitting there from before, the new team gets appended at the *next* key instead (e.g. `Teams[1]`), not overwriting the old one.
2. `BaseMap._instantiate_players()` (`BaseMap.gd:50`) does `GameManager.Teams[index].players.append(current_player)` — using the *new* player's own 0-based `team` index, which is `0` regardless of what key `instantiate_teams()` actually used for the new team's `ScoreManager`. So the new game's Player node gets appended into whatever was already sitting at `Teams[0]` — the **previous game's leftover team entry** — landing alongside that old game's Player node reference, which by this point has already been `queue_free()`'d (`PauseMenu._on_exit_to_main_menu_pressed()` frees the old scene; `reload_current_scene()` for Restart frees it implicitly too).
3. The next time a unit dies in the new game, `GameManager.sync_score_bounty()` / `add_score_bounty_for_players()` / `reset_combo_timer_for_players()` all iterate `Teams[team_id].players` and call `.score_hud.something` on every entry — including the stale, already-freed Player node from the previous game. That's exactly the shape of a "previously freed instance" error.
4. Separately, the *old* game's `ScoreManager` node (added directly under `get_tree().root`, not under the game scene, so `present_scene.queue_free()` never reaches it) is simply leaked — still alive, just orphaned — while the *new* `ScoreManager` this game actually needs ends up parked at the wrong key (e.g. `Teams[1]`) that no player's `team` index will ever map to in a 1-team game.

**Why Restart is the most likely trigger, not just "start → exit → start again":** `_on_restart_pressed()` calls `get_tree().reload_current_scene()` directly — it re-runs `BaseMap._ready()` → `_instantiate_players()` in the *same session*, with no menu round-trip at all. Every single Restart re-triggers this exact sequence.

**The fix — a new, narrower `GameManager.reset_teams()` that only touches `Teams` (not `Players`), called from one place: the top of `BaseMap._instantiate_players()`.** It has to be `Teams`-only, not the full `clear_data()`, because `Players` is legitimately populated *before* the scene loads (by `MapSetup.gd`/`MultiplayerSetup.gd`) and must survive into `_instantiate_players()`'s own loop — wiping it here would break every fresh game start, not just fix Restart:

```gdscript
# GameManager.gd
func reset_teams():
	for team_id in Teams:
		if is_instance_valid(Teams[team_id].score_manager):
			Teams[team_id].score_manager.queue_free()
	Teams = {}
```

```gdscript
# BaseMap.gd — _instantiate_players(), one added line at the top
func _instantiate_players():
	GameManager.reset_teams()
	var index = 0
	if PlayerScene == null:
		PlayerScene = preload("res://src/player/Player.tscn")
	for player_id in GameManager.Players:
		...
```

**Why this one call site covers all three trigger paths, instead of patching each menu script separately:** `_instantiate_players()` only runs on the non-loaded-game branch of `BaseMap._ready()` — exactly the branch every fresh-start and every Restart goes through, and exactly the branch the loaded-game path (`_instantiate_data_from_load()`, which already gets a correct `GameManager.clear_data()` call upstream from `SaveLoadManager.load_game()`) does not. A single `reset_teams()` call here is a no-op on the very first game of a session (`Teams` is already empty) and correctly clears stale state on every subsequent fresh start or restart, without needing to also patch `MapSetup.gd`, `MultiplayerSetup.gd`, and `PauseMenu.gd`'s restart handler individually (and risk missing one of them).

---

## Bug 8 — `VisionRange` detection and body-blocking share one collision layer — deferred, not fixed yet, notes below are for when this gets revisited

**Added 2026-08-01**, from the same fog-of-war/unit-death investigation as the fix now written up in `notes/2026-07-31_fog-of-war/fog_of_war_implementation.md` ("Known bug: enemy death animations get cut off"). That doc's fix (making `FogOfWar._update_enemy_unit_visibility()` dying-aware) already resolves the actual reported symptom on its own. This entry exists to record the deeper cause and the developer's own instinct that separating the two concerns is "genuinely the correct call," plus the case for *not* doing it yet — so the decision doesn't need to be re-derived from scratch whenever it comes back up.

**Where:** `UnitStateMachine.set_dying_state()` (`parent.collision_shape.disabled = true`) and `Unit.tscn`/`Lizardkin.tscn`'s `CollisionShape2D`/`VisionRange` node definitions (both on `collision_layer`/`collision_mask = 2`).

**The problem:** a unit's own physical `CollisionShape2D` and its detectability by other units' `VisionRange` Area2D are the same collision layer. Disabling the shape for one reason (stopping a dying unit's body from blocking movement/targeting) also fires as a false "left vision" signal for an unrelated reason (fog/vision tracking), since both concerns are read off the same layer bit.

**Confirmed impact:** the fog-visibility bug (death animation cut short) — fixed separately, see above. **Not yet confirmed:** whether this also causes a real combat bug via `possible_targets`, which is built off the same `VisionRange` Area2D (`Unit._on_VisionRange_body_exited` drops from both `possible_targets` and `units_in_vision_range` in the same call). Plausible in theory — every other unit would "lose" a dying target from `possible_targets` a few frames early — but not observed as an actual gameplay problem, and there's a reasonable argument it's inert in practice (nothing should be initiating a fresh attack on an already-dying unit anyway).

**The case for splitting the layers (the developer's instinct, and it's a reasonable one):** it's the actual root cause, not a symptom-level patch — vision-detection and physical-collision are two different concerns that happen to share a bit today, and untangling them removes the false-signal problem at the source instead of compensating for it downstream in every consumer (fog now, potentially targeting later, potentially something else in the future).

**Devil's advocate — reasons to hold off for now:**

1. **The only confirmed bug is already fixed**, and by something that had to exist anyway (fog needs to reason about its own "was this visible" state regardless of what caused a vision-loss signal). The `possible_targets` concern is speculative — worth confirming it's a real, observable problem before spending a broader fix on it.
2. **A much cheaper alternative might close the speculative gap without touching any collision layers at all:** a one-line guard in `Unit._on_VisionRange_body_exited` — skip the removal if `body.is_dying()` — keeps a dying unit in both `units_in_vision_range` and `possible_targets` until it's actually freed, no scene/layer changes anywhere. (Trade-off: during the ~0.6s death animation, this can't distinguish "still actually in range" from "dying, so held over" — but a dying unit doesn't move, so the only way that distinction would matter is an *observer* moving away mid-animation, the same narrow edge case the fog fix above already accepts.) If this turns out sufficient, the layer split has nothing left to fix.
3. **Collision layers are a scarce, shared resource in this project, and are already being spent deliberately** — Bug 2 above just claimed layer 3 for `MouseDetection`; RayCast2D avoidance already sits on layer 2 alongside body-blocking. Claiming another discrete layer now, for a not-yet-confirmed second-order bug, spends part of that budget before Phase 10 (buildings) or future unit types (Scout, etc.) have had a chance to make their own claims on it.
4. **Consistent with how this project already treats similar calls** — `fog_of_war_implementation.md`'s own "Buildings, later" and "Save/load" sections both explicitly defer infrastructure until it's demonstrated to actually matter, rather than building it ahead of confirmed need. Treating this the same way (log it, don't build it) is the same policy, not a special exception.

**Recommendation:** leave as deferred debt. If a real combat-targeting symptom from this coupling ever actually surfaces in play, try the one-line `is_dying()` guard in `Unit._on_VisionRange_body_exited` first — it's the cheapest thing that could possibly fix it, and only reach for the full collision-layer split if that guard turns out not to be enough.

---

## Bug 9 — Bug 7's own fix crashes the game on launch, because `reset_teams()` runs *after* `Teams` was already (re)built for this game, with nothing to rebuild it afterward

**Added 2026-08-02**, from actually wiring in Bug 7's fix and hitting a crash on start.

**Where:** `maps/templates/BaseMap.gd`'s `_instantiate_players()` (the exact line Bug 7 added), plus `ui/MapSetup.gd`'s `_on_start_button_pressed()` and `ui/MultiplayerSetup.gd`'s `start_game()`/`send_player_information()`.

**The problem:** `GameManager.instantiate_teams(n)` is called in the setup menus — `MapSetup.gd:59` (`instantiate_teams(1)`, hardcoded) and `MultiplayerSetup.gd:54` (`instantiate_teams(2)`, hardcoded) — **before** the map scene ever loads. Once the map scene loads, `BaseMap._ready()` calls `_instantiate_players()`, whose first line (Bug 7's fix) is `GameManager.reset_teams()` — which wipes the `Teams` dict that the setup menu just built *for this very game*, two lines before the loop does `GameManager.Teams[index].players.append(current_player)` on what is now an empty dict. That's an immediate crash on **every** fresh game start, not just Restart.

**Why Bug 7's original design missed this:** it was chasing the Restart path specifically (`reload_current_scene()` re-running `_ready()` with no setup-menu round-trip, so stale `Teams` from the *previous* game would otherwise leak forward) and reasoned `reset_teams()` would be "a no-op on the very first game of a session (`Teams` is already empty)." That's only true before the setup menu's own `instantiate_teams()` call — it doesn't account for the setup menu having already populated `Teams` for the *upcoming* game earlier in the same call chain, and it never added anything to rebuild `Teams` afterward for either path (fresh start or Restart).

**Also confirmed while investigating this:** `MapSetup.gd` already has a `TeamOptionButton` that lets the player pick a team, and `Players[player_id].team` already carries that choice — but `_instantiate_players()` clobbers it right back to the sequential loop index (`GameManager.Players[player_id].team = index`) a few lines later, so no team selection has ever actually reached gameplay, independent of this crash. `instantiate_teams()`'s count is hardcoded per menu (1 / 2) rather than derived from how many teams the current `Players` data actually needs.

**The fix — stop pre-building `Teams` in the setup menus, and make `_instantiate_players()` derive and (re)build `Teams` itself from whatever `GameManager.Players` currently holds.** This makes it path-independent: fresh start and Restart both end up running the exact same team-construction logic, so it no longer matters whether a setup menu ran first.

`maps/templates/BaseMap.gd` — `_instantiate_players()`, full replacement:

```gdscript
func _instantiate_players():
	GameManager.reset_teams()
	var index = 0
	# If we have no PackedScene, load the scene manually.
	if PlayerScene == null:
		PlayerScene = preload("res://src/player/Player.tscn")

	# Map each player's chosen/assigned team value (skirmish: TeamOptionButton
	# selection; multiplayer: join-order team) to a compact 0..n-1 team index,
	# since GameManager.Teams is keyed sequentially by instantiate_teams().
	var team_index_by_team_value = {}
	for player_id in GameManager.Players:
		var team_value = GameManager.Players[player_id].team
		if not team_index_by_team_value.has(team_value):
			team_index_by_team_value[team_value] = team_index_by_team_value.size()
	GameManager.instantiate_teams(team_index_by_team_value.size())

	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		var team_index = team_index_by_team_value[GameManager.Players[player_id].team]
		current_player.player_id = index
		current_player.team = team_index
		current_player.player_color = GameManager.Players[player_id].color
		GameManager.Players[player_id].team = team_index
		GameManager.Players[player_id].player_id = index
		GameManager.Teams[team_index].players.append(current_player)
		current_player.network_id = GameManager.Players[player_id].id
		add_child(current_player)
		player_map[index] = current_player
		#for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
			#if spawn.name == str(index):
				## I think we're going to have to modify the camera controls.
				## Current spawn implementation breaks camera, we might want to revisit this.
				#current_player.global_position = spawn.global_position
		index += 1
```

Two loops over `GameManager.Players` in a row is safe here — Godot dictionaries preserve insertion order and nothing mutates `Players` between them, so both loops see the same order and `team_index_by_team_value` lines up correctly on the second pass.

`ui/MapSetup.gd` — `_on_start_button_pressed()`, remove the now-redundant `instantiate_teams(1)` call (it would otherwise build a `ScoreManager` that `reset_teams()` immediately frees a moment later):

```gdscript
func _on_start_button_pressed() -> void:
	# Set the game type
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	
	# Add the player to Game Manger
	GameManager.Players[0] = {
		"name": "Default Player",
		"id": 1,
		"player_id": 0,
		"color": color_dropdown.get_selected_color_id(),
		"team": team_option_button.selected
	}
	
	var scene = load(selected_map.scene_path).instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	queue_free()
```

`ui/MultiplayerSetup.gd` — drop the hardcoded `instantiate_teams(2)`, and give each joining player their own team value at join time (`Players.size()` at the moment of insertion gives 0, 1, 2... in join order) instead of hardcoding `0` for everyone, per "multiplayer: each player gets their own team, for now":

```gdscript
@rpc("any_peer", "reliable")
func send_player_information(player_name: String, id: int, color: String):
	if !GameManager.Players.has(id):
		# This needs to be changed, but this has HUGE potential.
		GameManager.Players[id] = {
			"name": player_name,
			"id": id,
			"player_id": 0,
			"color": color,
			"team": GameManager.Players.size(),
		}
		
	if multiplayer.is_server():
		for player_id in GameManager.Players:
			send_player_information.rpc(GameManager.Players[player_id].name, player_id, GameManager.Players[player_id].color)
		
# "authority" means that only the authority can call it?
@rpc("any_peer", "call_local", "reliable")
func start_game():
	# Set the game type
	GameManager.set_game_type(GameManager.MULTI_PLAYER)
	GameManager.is_loaded_game = false

	var scene = load("res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn").instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	self.hide()
```

Only `send_player_information()` (added `"team": GameManager.Players.size(),`) and `start_game()` (removed `GameManager.instantiate_teams(2)`) change in this file — everything else is unchanged. `GameManager.gd` itself needs no changes; `reset_teams()`/`instantiate_teams()` were already correct in isolation, the bug was purely in *when* and *how* they were being invoked around `_instantiate_players()`.

**Scope note — what this doesn't cover:** with only one skirmish player and no AI opponent yet, picking "Team 2" on the `TeamOptionButton` still only creates one team, since only one player exists to populate it — expected given skirmish's current one-human-player-only reality, not a new bug. A neutral/teamless-units concept (for wildlife-style units that still fight when approached) was raised alongside this bug but deliberately deferred as separate, larger scope — no reserved team id or targeting-rule change exists anywhere in the codebase yet, and it needs its own design pass rather than folding into this crash fix.

---

## Bug 10 — Restart after loading a save crashes with "previously freed" `score_hud`, because `is_loaded_game` is never reset

**Where:** `ui/PauseMenu.gd`'s `_on_restart_pressed()`, interacting with `GameManager.is_loaded_game` and `maps/templates/BaseMap.gd`'s `_ready()` branch.

**The problem, confirmed by tracing the full call chain:** `GameManager.is_loaded_game` is set `true` exactly once, in `SaveLoadManager.load_game()` (`SaveLoadManager.gd:83`), and is reset back to `false` in exactly one place: `PauseMenu._on_exit_to_main_menu_pressed()`. Every fresh-start path (`MapSetup.gd:_on_start_button_pressed()`, `MultiplayerSetup.gd:start_game()`) also explicitly sets it `false` — per Bug 9's fix, this is now the established pattern every "start a game" path follows. `_on_restart_pressed()` is the one path that doesn't:

```gdscript
# ui/PauseMenu.gd — current code
func _on_restart_pressed() -> void:
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		get_tree().reload_current_scene()
```

So once a save has been loaded even once in a session, `is_loaded_game` stays `true` for the rest of that session — including through every subsequent Restart. `get_tree().reload_current_scene()` re-instantiates the map's `.tscn` fresh from disk, which has no Player/Unit nodes as children (those are only ever added at runtime, never baked into the map scene file). `BaseMap._ready()` then checks `is_loaded_game` and, since it's still `true`, takes the `_instantiate_data_from_load()` branch instead of `_instantiate_players()` — the one branch that does **not** call `GameManager.reset_teams()`:

```gdscript
# BaseMap.gd — _instantiate_data_from_load(), current code
func _instantiate_data_from_load():
	# Go through children nodes and add the Players to the Teams and player map.
	var children_nodes = get_children()
	for child in children_nodes:
		if child.is_in_group("Player"):
			GameManager.Teams[child.team].players.append(child)
			player_map[child.player_id] = child
	...
```

Since the reloaded scene has no `Player`-group children, this loop appends nothing — but it also never clears `GameManager.Teams[team_id].players`, which is still holding references to the *previous* session's Player nodes, all of which `reload_current_scene()` just freed. Back in `_ready()`:

```gdscript
if GameManager.is_loaded_game:
	GameManager.resume_all_combo_timers()
```

`resume_all_combo_timers()` walks that stale `players` list and calls `player.score_hud.resume_combo_hud_timer()` on a freed Player node — that's your exact error, at your exact line:

```
Invalid access to property or key 'score_hud' on a base object of type 'previously freed'.
GameManager.gd:97
```

**Why it took a load-then-restart sequence to surface:** on a session where you never load a save, `is_loaded_game` is always `false`, so every Restart correctly takes the `_instantiate_players()` branch (which does call `GameManager.reset_teams()`, per Bug 9's fix) — no crash. The bug only fires once `is_loaded_game` has been flipped `true` by a load and then never flipped back before the next Restart. Given the same session's testing notes above this bug (loading a save mid-death-animation), this is almost certainly exactly the sequence that hit it.

**The fix — one added line, matching the pattern every other "start a game" path already follows:**

```gdscript
# ui/PauseMenu.gd — _on_restart_pressed(), one added line
func _on_restart_pressed() -> void:
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		GameManager.is_loaded_game = false
		get_tree().reload_current_scene()
```

This makes Restart behave the same way as every other fresh-start entry point: `BaseMap._ready()` takes the `_instantiate_players()` branch, which (per Bug 9) correctly calls `GameManager.reset_teams()` and rebuilds `Teams` from `GameManager.Players` — data that survives the reload intact, since it's plain config (id/color/team), not live node references. Restart goes back to being a genuine fresh restart rather than a half-executed "load" with nothing left to load from.

---

## Bug 11 — A unit restored into a commander's selection on load never gets its `unit_died` signal reconnected

**Where:** `maps/templates/BaseMap.gd`'s `_set_unit_selection()`, compared against `src/player/Player.gd`'s `_execute_box_selection()` and `_deselect_all()`.

**Correction, 2026-08-02, from developer clarification:** the write-up originally below misdiagnosed *which* unit the disconnect error was about. It read the error as the dying Lizardkin (the save-time victim) leaking a stale reference into `weakref_selected`/`selected`. The developer pointed out the Lizardkin was never selected at all — they were controlling the Deathknight (the killer), not the victim. Re-reading `_deselect_all()` confirms the correction: the `.disconnect()` call only runs *inside* `if reference:` — i.e. only when `unit.get_ref()` is non-null, meaning the unit is still alive at that moment. A freed unit would skip that whole block and never reach the disconnect line, so "a freed unit threw this" was never actually possible from this code as written. **The unit that threw the error was whatever the developer had selected and issued the kill command with (the Deathknight) — restored into `weakref_selected` by the load, same as any selected unit would be, but never reconnected to `unit_died`.** The Lizardkin's death was incidental to this specific error; the same error would fire on load + next-click even if nothing had died in the save at all, as long as *something* was selected at save time. The root cause, the affected code, and the fix are unchanged from the original diagnosis — only the "which unit, and does something have to die first" part of the story was wrong. Left the original text below (struck through in spirit, not deleted) so the correction is traceable against what was first written.

**The trigger that actually surfaced it:** saving with a unit selected (here, the Deathknight, mid-attack-command against a Lizardkin), then loading and making any subsequent selection change (a click, a new move order — anything that calls `_deselect_all()`). Two clarifications on the specific units involved, both confirmed against the developer's actual account of the play session (not just re-read from the code in isolation): the Deathknight was fully healthy at the time (413/425 HP) — this bug has no relationship to a unit's health or dying status at all, only to whether it was `selected` at save time, so a healthy unit is exactly as susceptible as a hurt one. And the dying Lizardkin was a neutral, unowned unit (`unit.unit_owner == null`, per `ui/Minimap.gd:60`'s check for the grey-blip case) — since `_set_unit_selection()` only ever processes a unit when `unit.active_commander != null`, and a neutral unit never gets an `active_commander` (nothing can select it as "mine" — `_query_units_in_rectangle()` gates selection on `valid_commanders.has(player_id)`), the Lizardkin was never in scope for this function at all. It's excluded from this bug entirely, not just an incidental bystander. The quirky "Deathknight tweaked out because the dying Lizardkin's collision box was still there" behavior is a separate, harmless, self-resolving thing (see the scope note at the bottom) — it just happened to share a test session with this bug, not a cause of it. The log error itself:

```
Player.gd:129 @ _deselect_all(): Attempt to disconnect a nonexistent connection from 'UnitStateMachine:<Node#77762398245>'. Signal: 'unit_died', callable: 'Node2D(Player)::_on_unit_died'.
```

**The problem, confirmed by comparing the two places a unit gets added to `Player.selected`/`weakref_selected`:** the live-selection path connects the `unit_died` signal explicitly:

```gdscript
# Player.gd — _execute_box_selection(), current code
@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(unit_paths: Array[NodePath]):
	for path in unit_paths:
		var unit = get_node_or_null(path)
		if unit != null:
			selected.append(unit)
			weakref_selected.append(weakref(unit))
			if not unit.state_machine.unit_died.is_connected(_on_unit_died):
				unit.state_machine.unit_died.connect(_on_unit_died)
	...
```

But the load-restore path doesn't — it appends to the same two arrays without ever touching the signal:

```gdscript
# BaseMap.gd — _set_unit_selection(), current code
func _set_unit_selection(unit: Unit):
	# There should be no way to be selected and not have an active commander.
	if unit.active_commander != null:
		# At this point, "unit.active_commander" should be an ID value.
		var commander = player_map[unit.active_commander]
		unit.active_commander = commander
		if unit.selected == true:
			unit.select()
			commander.selected.append(unit)
			commander.weakref_selected.append(weakref(unit))
```

So any unit that's selected at save time (its `selected` flag saved `true`) comes back from `_set_unit_selection()` on load sitting in `weakref_selected`/`selected` with **no** `unit_died` connection — regardless of whether that unit, or any other unit, ever dies. The very next time `_deselect_all()` runs (any subsequent left-click, or any new command that deselects first), it walks `weakref_selected`:

```gdscript
# Player.gd — _deselect_all(), current code
@rpc("any_peer", "call_local", "reliable")
func _deselect_all():
	for unit in weakref_selected.duplicate():
		var reference = unit.get_ref()
		if reference:
			reference.deselect()
			selected.erase(reference)
			unit.get_ref().state_machine.unit_died.disconnect(_on_unit_died)
		weakref_selected.erase(unit)
	...
```

For that load-restored unit, `unit.get_ref()` is still non-null (it's alive) — so execution enters the `if reference:` branch, reaches `unit.get_ref().state_machine.unit_died.disconnect(_on_unit_died)`, and throws, because nothing ever connected that signal in the first place. This is the exact and complete cause of the error in the log: a live, still-selected unit, disconnected once too eagerly. No death and no freed object are required to reproduce it.

**The real hidden bug is a second-order consequence, not this error itself:** because that unit's `unit_died` was never connected, `Player._on_unit_died()` will never run for it if it *does* go on to die later in the same session (e.g. if the Deathknight itself dies in a later fight, still without ever having reconnected). At that point it gets freed while still sitting in `selected`/`weakref_selected`. The *next* `_deselect_all()` after that finds `unit.get_ref()` now null, skips the whole `if reference:` block (including `selected.erase(reference)`), and only removes it from `weakref_selected` — leaving a dangling reference to a freed object permanently stuck in `Player.selected`. That's the same downstream risk originally described, just correctly understood as a later, conditional consequence rather than something that happened in this exact session. It would have been harmless here only because `SelectionPanel.update_from_selection()` already guards its `selected[0]` read with `is_instance_valid()` — nothing guarantees every future consumer of `selected` will be that careful.

**The fix, in two parts — the actual root cause, plus a defensive backstop:**

1. **`BaseMap.gd`** — mirror `_execute_box_selection()`'s connect, so a unit restored from a save gets the exact same signal hookup a freshly box-selected unit gets:

```gdscript
# BaseMap.gd — _set_unit_selection()
func _set_unit_selection(unit: Unit):
	# There should be no way to be selected and not have an active commander.
	if unit.active_commander != null:
		# At this point, "unit.active_commander" should be an ID value.
		var commander = player_map[unit.active_commander]
		unit.active_commander = commander
		if unit.selected == true:
			unit.select()
			commander.selected.append(unit)
			commander.weakref_selected.append(weakref(unit))
			if not unit.state_machine.unit_died.is_connected(commander._on_unit_died):
				unit.state_machine.unit_died.connect(commander._on_unit_died)
```

2. **`Player.gd`** — make `_deselect_all()` clean up `selected` even when a `WeakRef` has already gone dead, instead of silently skipping it, and guard the disconnect call so a future gap like this one logs nothing instead of throwing:

```gdscript
# Player.gd — _deselect_all()
@rpc("any_peer", "call_local", "reliable")
func _deselect_all():
	# Go through and deselect each item, and reset the selected array.
	for unit in weakref_selected.duplicate():
		var reference = unit.get_ref()
		if reference:
			reference.deselect()
			selected.erase(reference)
			# Disconnect the signal that emits when a unit dies; The point of that
			# signal is to remove the unit from player selection.
			if reference.state_machine.unit_died.is_connected(_on_unit_died):
				reference.state_machine.unit_died.disconnect(_on_unit_died)
		else:
			# The unit was freed without _on_unit_died ever running for it (e.g. a
			# unit restored from a save, if that connection was ever missed again in
			# the future) - selected never got pruned for it, so do that here instead
			# of leaving a freed reference behind indefinitely.
			selected = selected.filter(func(s): return is_instance_valid(s))
		weakref_selected.erase(unit)

	# Reset pending command type for future commands
	_set_pending_command_type(Command.Type.NONE)
	
	command_card_ui.selection_panel.update_from_selection(selected)
```

**Why both parts, not just the root-cause fix:** part 1 is the actual bug — fixing it means a post-load unit death behaves exactly like a normal in-game death, `_on_unit_died()` runs, and `selected`/`weakref_selected` both get pruned immediately, no dangling reference ever forms. Part 2 is a cheap backstop that costs nothing on the normal path (the `else` branch only ever runs when a `WeakRef` is already dead, which after part 1 should no longer happen from this particular cause) but means if some *other* future code path ever forgets to connect `unit_died` the same way, the failure mode is "selection quietly self-heals" instead of "a freed object lingers in `selected` until something crashes on it."

**Confirms the quirky behavior itself needs no fix:** the dying-Lizardkin-collides-with-Deathknight moment you saw is a save/load timing edge case (saving mid-animation captures a unit that's alive-but-dying, and its collision shape re-enables on load since `set_load_state()` doesn't know to keep it disabled) — cosmetically odd, self-resolving in under a second, and not connected to either bug above. Worth a one-line note if it ever bothers future-you, but not something this pass touches.

---

## Bug 12 — Restart after Loading a save spawns the player with no units, because `reload_current_scene()` reloads the wrong scene file once a save has been loaded

**Where:** `ui/PauseMenu.gd`'s `_on_restart_pressed()`, interacting with `src/globals/SaveLoadManager.gd`'s `load_game()` and `ui/MapSetup.gd`'s `_on_start_button_pressed()`.

**Why this only showed up after fixing Bug 10, not before:** Bug 10's fix (`GameManager.is_loaded_game = false` before `reload_current_scene()`) was necessary and correct — without it, Restart-after-Load crashed immediately with the "previously freed `score_hud`" error, before the reloaded scene ever got far enough to reveal this second, independent bug. This is that bug, uncovered now that the crash in front of it is gone.

**The problem, confirmed by comparing what `current_scene` actually *is* on each path:**

Fresh Start (`MapSetup.gd:_on_start_button_pressed()`) instantiates the real, specific map file directly:

```gdscript
# MapSetup.gd — current code
var scene = load(selected_map.scene_path).instantiate()
get_tree().root.add_child(scene)
get_tree().set_current_scene(scene)
```

`selected_map.scene_path` is something like `res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn` — and that file has the map's TileMap *and* its default starting roster baked in directly as scene children, confirmed by reading the file:

```
# maps/SingleplayerTestMap/SingleplayerTestMap.tscn (excerpt)
[node name="SingleplayerTestMapTileMap" parent="." instance=ExtResource("3_kqd2l")]
[node name="lizardkin" parent="." instance=ExtResource("4_5kc3v")]
valid_commanders = [0]
...
[node name="Deathknight" parent="." instance=ExtResource("5_yuyhk")]
valid_commanders = [0]
```

So `current_scene.scene_file_path` after a Fresh Start correctly points at this real map file, and `reload_current_scene()` (which Godot implements as "re-instantiate whatever `current_scene.scene_file_path` is") correctly reloads it — TileMap, default units, and all. This is exactly why Fresh Start → Restart works.

Loading a save takes a completely different path, and deliberately so — `SaveLoadManager.load_game()`:

```gdscript
# SaveLoadManager.gd — load_game(), current code
var BaseMapScene = preload("res://maps/templates/BaseMap.tscn")
var base_map = BaseMapScene.instantiate()
base_map.name = "Game"
base_map.add_to_group("Game")
GameManager.is_loaded_game = true

# Add the tile map to the base map.
var TileMapScene = load(save_data.TileMapLocation)
var tile_map = TileMapScene.instantiate()
tile_map.add_to_group("TileMap")
base_map.add_child(tile_map)
...
get_tree().set_current_scene(base_map)
```

`base_map` is instantiated from `res://maps/templates/BaseMap.tscn` — the bare generic template (confirmed by reading it: just a `Node2D` with the `BaseMap.gd` script, no children at all) — not the real map file. This is the *correct* design for loading itself: a save should restore units exactly as they were in `save_data.Units`, not also spawn the map's default editor-placed roster on top of them. But it means `current_scene.scene_file_path` is now `res://maps/templates/BaseMap.tscn` — the empty template — for the rest of that session, until you exit to the main menu.

So when Restart calls `get_tree().reload_current_scene()` after a load, it faithfully reloads `BaseMap.tscn` — which has no TileMap, no default units, nothing. `BaseMap._ready()` (correctly, per Bug 10's fix) takes the `_instantiate_players()` branch since `is_loaded_game` is now `false`, and that does spawn a `Player` node from `GameManager.Players` (plain data that survives the reload fine) — but there's nothing in the reloaded scene for that player to own, because the one thing that would have provided starting units — the real map file — was never reloaded. Exactly the symptom described: the player loads in, but with no units.

**The fix — track which real map file is active independently of whatever the current scene's `scene_file_path` happens to be, and have Restart use that instead of trusting `reload_current_scene()`.** This needs to survive both a Fresh Start and a Load/save round-trip, so it's stored on `GameManager` (an autoload, already the natural owner of session-level state like `game_type`) and persisted through the save file the same way `game_type` already is.

1. **`GameManager.gd`** — one new field, and one line in `load_data()` to restore it (using `.get()` with a fallback so a pre-fix save file doesn't error, matching the same compatibility pattern Bug 5's `explored_cells` already uses):

```gdscript
# GameManager.gd — new field, alongside is_loaded_game
var is_loaded_game = false
var current_map_scene_path = ""
```

```gdscript
# GameManager.gd — load_data(), one added line
func load_data(game_manager_save_data: Dictionary):
	# This loads data from a save file and into the Game Manager.
	game_type = game_manager_save_data.game_type
	current_map_scene_path = game_manager_save_data.get("current_map_scene_path", current_map_scene_path)
	for player in game_manager_save_data.Players:
		Players[Players.size()] = player
	for team in game_manager_save_data.Teams:
		Teams[team.team_id] = {
			"players": [],
			"score_manager": null,
			"score_data": game_manager_save_data.Teams[team.team_id].score_data,
			"explored_cells": team.get("explored_cells", {}),
		}
```

2. **`ui/MapSetup.gd`** — set it the moment a fresh game actually starts, since this is the one place that already knows the real map path:

```gdscript
# MapSetup.gd — _on_start_button_pressed(), one added line
func _on_start_button_pressed() -> void:
	# Set the game type
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = selected_map.scene_path
	
	# Add the player to Game Manger
	GameManager.Players[0] = {
		"name": "Default Player",
		"id": 1,
		"player_id": 0,
		"color": color_dropdown.get_selected_color_id(),
		"team": team_option_button.selected
	}
	
	var scene = load(selected_map.scene_path).instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	queue_free()
```

`ui/MultiplayerSetup.gd`'s `start_game()` gets the same one-line treatment for consistency with how `is_loaded_game` is already set in both places — Restart is currently hidden for multiplayer (`PauseMenu.gd`'s `restart_button.visible = false` when `game_type == MULTI_PLAYER`), so this isn't fixing anything reachable today, but it keeps `current_map_scene_path` a reliable invariant ("always reflects the real active map") rather than one that's silently only true in single-player, ready for whenever Phase 8's multiplayer robustness work revisits Restart:

```gdscript
# MultiplayerSetup.gd — start_game(), one added line
@rpc("any_peer", "call_local", "reliable")
func start_game():
	# Set the game type
	GameManager.set_game_type(GameManager.MULTI_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = "res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn"

	var scene = load("res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn").instantiate()
	get_tree().root.add_child(scene)
	get_tree().set_current_scene(scene)
	self.hide()
```

3. **`src/globals/SaveLoadManager.gd`** — add the field to the `game_manager_data` template and populate it in `save_game_manager_data()`, reading straight from `GameManager.current_map_scene_path` (which is always correct at save time, whether this session started fresh or was itself loaded from an earlier save):

```gdscript
# SaveLoadManager.gd — game_manager_data template, one added key
var game_manager_data: Dictionary = {
	"game_type": "",
	"current_map_scene_path": "",
	"Players": [],
	"Teams": [],
}
```

```gdscript
# SaveLoadManager.gd — save_game_manager_data(), one added line
func save_game_manager_data():
	# GameManager data is global, so we can just save the information here.
	var game_manager_data_copy = game_manager_data.duplicate()
	game_manager_data_copy.game_type = GameManager.game_type
	game_manager_data_copy.current_map_scene_path = GameManager.current_map_scene_path
	
	# Save Player data in Game Manager
	...
```

4. **`ui/PauseMenu.gd`** — the actual fix: stop trusting `reload_current_scene()`'s "reload whatever file the current scene came from" behavior, and explicitly reload the tracked real map path instead, using the same manual instantiate/add_child/set_current_scene/queue_free pattern this file already uses everywhere else (`_on_exit_to_main_menu_pressed()`, `_on_options_pressed()`) rather than introducing a third, inconsistent scene-transition style:

```gdscript
# PauseMenu.gd — _on_restart_pressed(), full replacement
func _on_restart_pressed() -> void:
	if GameManager.get_game_type() == GameManager.SINGLE_PLAYER:
		_resume()
		_hide_menu()
		GameManager.is_loaded_game = false
		var present_scene = get_tree().current_scene
		var map_scene = load(GameManager.current_map_scene_path).instantiate()
		get_tree().root.add_child(map_scene)
		get_tree().set_current_scene(map_scene)
		present_scene.queue_free()
```

This makes Restart correct regardless of how the current session got here — Fresh Start or Load — because it no longer depends on `current_scene.scene_file_path` happening to be the right thing. It always reloads the map `GameManager` has been explicitly tracking, and `BaseMap._ready()` sees a real map instance (TileMap, default units, everything) with `is_loaded_game` correctly `false`, taking the same `_instantiate_players()` path Bug 9 already fixed.

**Compatibility note, same shape as Bug 1's:** a save file written before this fix has no `current_map_scene_path` key. `GameManager.load_data()`'s `.get(..., current_map_scene_path)` fallback means loading such a save won't error — it just leaves whatever `current_map_scene_path` was already set to (empty string, if this is a fresh process that went straight to Load without a Fresh Start first). Restarting *after* loading a save that old would then try to `load("")`, which fails. Same as Bug 1: fine for a pre-release solo project with no save-compatibility promise yet, not worth guarding further — just don't be surprised if a Restart after loading an *old* save file behaves oddly; save the game again once this fix is in, and its save file will carry the field correctly from then on.
