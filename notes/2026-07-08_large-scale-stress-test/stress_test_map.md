# Feature: Large-Scale Stress Test Map + Unit Spawner Tool

**Status:** Not started — design/implementation guide.
**Phase:** Phase 5, direct follow-on to `notes/2026-07-08_main-menu-adjustments/`, per developer request 2026-07-08.
**Relates to:** `scaling_architecture_notes.md` (sibling doc — what to watch for once this map exists), `notes/2026-07-08_main-menu-adjustments/main_menu_and_single_player_menu.md` (this map registers into that doc's `MapRegistry`), `notes/2026-07-03/refactor_camera.md` and `resolution_and_display_settings.md` (this map is the first real test of that work at scale), `notes/completed/2026-05-08/known bugs` re: `SaveLoadManager`'s position-keyed unit identity

---

## The Core Design Decisions, Up Front

1. **Units are spawned procedurally, not hand-placed.** `SingleplayerTestMap.tscn` places its 11 units as individually hand-authored scene nodes (each with its own `position`, `player_id`/`valid_commanders`) — fine at 11, unworkable at 400. A small `UnitSpawner` node/script generates a grid of units at runtime instead.
2. **This is a deliberate trade against hand-curated placement, and that's fine here.** Procedural grid placement can't give you a carefully designed scripted encounter — that's exactly right for a real Custom Scenario or campaign map later, where the developer wants hand-placed control. This map's entire purpose is "big open field, lots of units," so procedural placement is the correct tool for this specific job, not a shortcut being taken everywhere.
3. **Registers as a Custom Scenario, not Skirmish**, in the `MapRegistry` from `main_menu_and_single_player_menu.md` — it's a specific, purpose-built test map (like the existing `SingleplayerTestMap`), not a generic reusable spawn-points-only competitive map.
4. **Terrain stays simple for v1, and deliberately doesn't introduce navmesh-based pathfinding.** Neither existing map has a `NavigationRegion2D` — units currently move in straight lines with raycast-based local steering, not real navmesh routing (see `scaling_architecture_notes.md`). Adding a `NavigationRegion2D` to this map would be a legitimate thing to want eventually (for the "rocks and stuff" to be real pathfinding obstacles, not just physical collision), but doing it in the same pass as the population stress test would confound two variables at once — you wouldn't know whether a slowdown came from unit count or from newly-active navmesh queries at high agent concurrency. Ship v1 with simple `StaticBody2D` collision-only obstacles, matching current live behavior exactly; treat "add a real navmesh" as its own deliberate follow-up decision once you've seen how the simpler version performs.
5. **Target population is 200 vs. 200 (400 total)**, matching the population cap under consideration — chosen as the intended worst-case ceiling, not an arbitrary round number.
6. **Test in single-player/local mode first, multiplayer second.** `scaling_architecture_notes.md` separates CPU-bound hurdles (matter even solo) from networking-specific ones (only matter with a second connected peer). Validating solo performance first isolates which layer any slowdown is actually coming from before adding a second machine into the mix.

---

## Background

### How maps are authored today

`SingleplayerTestMap.tscn` hand-places every unit as an instanced child node with an explicit `position`:

```
[node name="lizardkin" parent="." unique_id=1572761101 instance=ExtResource("4_5kc3v")]
position = Vector2(30, 29)
valid_commanders = [0]
...
[node name="Lizardkin" parent="." unique_id=1434593355 instance=ExtResource("4_5kc3v")]
position = Vector2(443, 31)
player_id = 1
```
(`kobolds_rts/maps/SingleplayerTestMap/SingleplayerTestMap.tscn:17-60`)

Worth noting: this file mixes the pre- and post-unit-identity-refactor conventions — the player's own units still use `valid_commanders = [0]` while the enemy units already use the new `player_id = 1` field. That's a pre-existing inconsistency in this specific map file, unrelated to this doc; not something to fix here, just don't copy the `valid_commanders` pattern into the new map — use `player_id` exclusively, matching the direction the codebase is actually moving (the `valid_commanders` cleanup is intentionally deferred until Archon Mode, per prior discussion).

### How map ownership resolution works — and why spawn order/placement matters

`BaseMap._ready()` resolves unit ownership with a **non-recursive** scan of its own direct children only:

```gdscript
func _ready():
	get_tree().paused = true
	_enable_y_sort()
	if GameManager.is_loaded_game:
		_instantiate_data_from_load()
	else:
		_instantiate_players()
	for child in get_children():
		if is_instance_of(child, Unit):
			_set_unit_owner(child)
			_set_unit_selection(child)
		if child.is_in_group("TileMap"):
			_set_map_dimensions(child)
	_set_movement_groups()
	_initialize_player_cameras()
	...
	get_tree().paused = false
```
(`kobolds_rts/maps/templates/BaseMap.gd:9-35`)

`get_children()` is **not** recursive — it only sees direct children of the map root (the `Game` node), not grandchildren. This is the one detail that makes or breaks a runtime spawner: **spawned units must end up as direct children of the map root, not children of the spawner node itself**, or this loop will silently never find them and they'll never get an owner, selection wiring, or a camera.

Godot's node lifecycle already works in the spawner's favor here without any core code changes: `_ready()` fires bottom-up (children before their parent). If `UnitSpawner` is placed as a child of the map root in the `.tscn`, its own `_ready()` fires *before* `BaseMap._ready()` runs the loop above — so as long as the spawner adds each unit via `get_parent().add_child(unit)` (making them siblings of the spawner, i.e. direct children of the map root) rather than `add_child(unit)` (which would nest them under the spawner, invisible to the loop), they'll already be present by the time `BaseMap._ready()`'s ownership scan runs. No changes to `BaseMap.gd` are needed.

There's already a stale hint of a similar idea in the codebase — a commented-out block anticipating named spawn points:
```gdscript
#for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
	#if spawn.name == str(index):
		## Current spawn implementation breaks camera, we might want to revisit this.
		#current_player.global_position = spawn.global_position
```
(`BaseMap.gd:53-57`, currently dead code, applies to `Player` nodes not `Unit` nodes) — not being resurrected here, just worth knowing it exists if you want named spawn regions for a future scenario.

---

## What to Build

### 1. `UnitSpawner.gd` (new, reusable)

```gdscript
extends Node2D
class_name UnitSpawner

@tool
@export var unit_scene: PackedScene
@export var unit_count: int = 200
@export var player_id_for_units: int = 0
@export var columns: int = 20
@export var spacing: Vector2 = Vector2(24, 24)

func _ready() -> void:
	if Engine.is_editor_hint():
		_clear_preview_children()
	for i in unit_count:
		var unit = unit_scene.instantiate()
		unit.position = position + Vector2(i % columns, i / columns) * spacing
		unit.player_id = player_id_for_units
		get_parent().add_child(unit)
```

The `@tool` annotation means this also runs *inside the Godot editor*, so dragging `unit_count` from 50 to 200 to 800 shows the actual grid live in the 2D viewport without pressing Play — useful for visually sanity-checking density and spacing before ever running the stress test itself. (`_clear_preview_children()` needs a real implementation that removes previously-spawned preview nodes before regenerating — otherwise every edit compounds instead of replacing. A simple approach: have the spawner track the instance IDs or names of nodes it created and free them at the start of `_ready()`.)

Add two instances to the new map — one for the player's 200 units, one for the enemy's 200 — each with a different `position` (spawner origin) and `player_id_for_units`.

**Verify via testing, don't assume:** confirm that units added via `get_parent().add_child()` inside a child node's `_ready()` are actually visible in the parent's `get_children()` by the time the parent's own `_ready()` runs. This should hold given Godot's documented bottom-up `_ready()` ordering, but it's exactly the kind of timing assumption worth a quick manual check (e.g., a temporary `print(get_children().size())` at the top of `BaseMap._ready()`) before relying on it for 400 units. If it doesn't hold for some reason, the fallback is straightforward: have `UnitSpawner` call `_set_unit_owner()`/`_set_unit_selection()` on each unit itself right after creating it, instead of relying on `BaseMap` to discover them.

Also verify the spawned units inherit the `"Unit"` group membership that code like `Unit._on_VisionRange_body_entered()`'s `body.is_in_group("Unit")` check depends on — this should come for free since `Lizardkin.tscn`/`Deathknight.tscn` inherit from `Unit.tscn`, which should already declare the group at the scene level, but confirm rather than assume.

### 2. The map itself: `maps/StressTestMap/`

Follow the exact same structure as `SingleplayerTestMap`: a `Game` root (`extends BaseMap`) with a `TileMap` child. Keep terrain simple — an open field large enough to comfortably hold two 200-unit grids with room to maneuver between them, plus a handful of `StaticBody2D` rocks/obstacles for collision (not navmesh) testing, per decision 4 above. Size it generously — one of this map's explicit jobs is giving the camera/resolution work in `notes/2026-07-03/` something actually large to be tested against, and giving a future minimap something worth looking at.

### 3. Register it in the `MapRegistry`

Per `main_menu_and_single_player_menu.md`'s `MapInfo`/`MapRegistry` design, add a new `.tres` under `maps/map_info/`:

```gdscript
category = MapInfo.Category.CUSTOM_SCENARIO
display_name = "Stress Test"  # rename to taste
scene_path = "res://maps/StressTestMap/StressTestMap.tscn"
```

This is what makes goal #1 (picking between two real Custom Scenarios) actually work — no additional menu code needed, the map-setup screen from that doc already lists whatever's in the registry.

---

## How This Map Serves Its Other Three Goals

- **Resolution/camera testing (goal 2):** just having a map several times larger than `SingleplayerTestMap` is the test — play it at different window resolutions/zoom levels from `notes/2026-07-03/`'s work. Seeing past the map edge when fully zoomed out on a big map is expected (same behavior as Age of Empires II's camera), not a bug to chase.
- **Minimap groundwork (goal 3):** nothing to build now — a map this size is simply a much more honest test subject for a future minimap than the small existing test map would be, since a minimap's value is proportional to how much of the world you can't see at once.
- **Large-scale stress test (goal 4):** this is what `scaling_architecture_notes.md` is for — once this map exists and runs, that doc tells you what to look at and in what order.

---

## Common Mistakes to Avoid

**Using `valid_commanders` instead of `player_id` when configuring spawned units.** The existing test map has a leftover inconsistency here — don't copy it into new content. Use `player_id` exclusively.

**Adding a `NavigationRegion2D` to this map in the same pass as the population increase.** Per decision 4, that changes two variables at once (unit count and a newly-active pathfinding subsystem) and will make it impossible to tell which one caused any slowdown you see. Do it as a deliberate, separate follow-up if you decide you want it.

**Spawning units as children of the `UnitSpawner` node instead of the map root.** `BaseMap._ready()`'s ownership scan is non-recursive — nested units will be silently invisible to it, and will never get an owner, selection, or a working camera.

**Forgetting to implement `_clear_preview_children()` before relying on the `@tool` live-preview behavior.** Without it, every edit in the editor compounds a new batch on top of the old one instead of replacing it.

---

## Implementation Steps

1. Build `UnitSpawner.gd` with the exported fields above; implement `_clear_preview_children()`.
2. Create `maps/StressTestMap/` (`Game` root extending `BaseMap`, a `TileMap` child, simple open terrain + a few collision-only rock obstacles).
3. Add two `UnitSpawner` instances to the map (player side, enemy side), each configured for ~200 units.
4. Manually verify: run the map, confirm all ~400 units get correct ownership/selection (player's units are selectable and commandable, enemy's are not), confirm camera initializes correctly for the player.
5. Register the map in the `MapRegistry` as a `CUSTOM_SCENARIO` entry per `main_menu_and_single_player_menu.md`.
6. Manually verify: from the Single Player menu, Custom Scenario now lists two maps, and both load correctly.
7. Play a full match on this map with the architecture completely unchanged, using Godot's built-in profiler (Debugger → Profiler / Monitors tabs) running throughout, before making any changes from `scaling_architecture_notes.md`.

---

## Definition of Done

- [ ] `UnitSpawner.gd` built, `@tool`-annotated, with working preview-clearing
- [ ] `StressTestMap` built with simple terrain and two `UnitSpawner` instances (~200 units each side)
- [ ] Manually verified: spawned units get correct ownership, selection, and camera behavior with no changes to `BaseMap.gd`
- [ ] Map registered in the `MapRegistry` as a Custom Scenario; both Custom Scenario maps selectable and loadable from the Single Player menu
- [ ] A full 200v200 match has been played through once, profiler running, with zero architecture changes from `scaling_architecture_notes.md` applied — this run is what that doc's proposed fixes should be validated against, not assumed
