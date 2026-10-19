# Stress-Test Profiling Plan + Hypotheses (2026-10-03)

**Status:** Diagnosis from reading the code. **Nothing here has been measured yet.** The plan is: do the profiling session in Part 2, fill in the results template (Part 3), then come back and turn the confirmed hypotheses into concrete fixes.
**Branch:** `optimizations_first_pass` (after the first round of optimizations was applied and tested).
**Relates to:** `notes/2026-09-20_optimization-pass/optimization_and_polish_plan.md` (the previous round), `notes/2026-07-08_large-scale-stress-test/*`.

---

## Part 0 — What was observed

From the playtest on `StressTestMap` after the first optimization pass:

- Loading the map, moving one or two units, and scrolling the camera all run fine.
- Ordering **9 units** to move → ~0.5 s pause, then they go.
- Ordering **200 units** → long freeze, then they move, and the game is choppy while they march.
- **200v200 combat** → choppy throughout; it only got noticeably faster once ~60% of units were dead, and was still choppy then.
- **Other maps show no slowdown.**

One hot frame during combat in the profiler:

| Item | Calls | Time |
|---|---|---|
| `UnitStateMachine._physics_process` | 312 | 52.42 ms |
| `UnitStateMachine._state_logic` | 312 | 39.37 ms |
| `Unit.move_to_target` | 732 | 24.02 ms |
| `Unit.move_along_path` | 484 | 12.66 ms |
| `FogOfWar._on_update_timer_timeout` | 1 | 10.81 ms |
| `UnitStateMachine._get_transition` | 312 | 10.58 ms |
| `FogOfWar._stamp_vision` | 1 | 8.49 ms |
| `AnimationController._physics_process` | 312 | 7.16 ms |
| `Unit.closest_enemy_within_range` | 732 | 4.70 ms |
| `AnimationController._update_directional_facing` | 121 | 3.39 ms |
| `Unit._get_viable_ray` | 502 | 0.82 ms |
| **Frame Time** | | **250.55 ms** |
| **Physics 2D** | | **94.99 ms** |
| Physics Time | | 30.52 ms |
| Process Time | | 17.24 ms |

Takeaways:
- **Physics 2D (~95 ms) is the single biggest bucket** — bigger than all GDScript combined. That's Godot's C++ physics engine, so it's slow because of *how much work we give it*, not because of the language.
- `move_to_target` / `move_along_path` look expensive partly because they call `move_and_slide()`, whose native cost is attributed to the calling script function.
- `closest_enemy_within_range` at 4.7 ms is no longer a big problem. The first optimization pass worked there.
- The call counts don't agree with each other (732 `move_to_target` calls vs 312 `_physics_process` calls, even though `move_to_target` is only called from `_state_logic`). Possibly the frame covered more than one physics tick. Don't read too much into the counts. Part 2 measures ticks-per-frame directly.

---

## Part 1 — Hypotheses (ranked)

### H1 — The navmesh is ~60,000 tiny polygons → path queries are expensive (command lag)

`StressTestMapTileMap.tscn` gives the grass tile a 32×32 `NavigationPolygon`, so **every grass tile is its own navmesh polygon**. On a 252×252 map that's up to ~63,500 polygons (minus boulders). Every path query runs A* over a graph that size.

Issuing the command itself is cheap (`Player.issue_units_command()` just duplicates 200 dictionaries). The cost lands one tick later: each unit got a new `navigation_agent.target_position`, so its next `get_next_path_position()` runs a **synchronous path query on the main thread**. 9 units = 9 big queries = the half-second pause; 200 units = the freeze. Small maps have small navmeshes, so they're fine.

**What would confirm it:** Navigation 2D polygon count in the tens of thousands, and a single `map_get_path()` taking milliseconds (or tens of ms) instead of microseconds.

**Likely fix:** bake one `NavigationRegion2D` for the map instead of per-tile nav polygons. Boulders become baked-out obstructions, and per-tile navigation on the grass `TileMapLayer` is turned off. This should take the polygon count from tens of thousands down to hundreds. Full steps are in Part 4.

### H2 — Vision `Area2D`s detect *each other* → physics pairs explode in dense blobs (combat choppiness)

`VisionRange` (radius 100) never sets `collision_layer`, so it sits on **layer 1**, and `monitorable` defaults to **on**. Its mask is also 1. So every unit's vision circle forms a physics pair with every *other unit's vision circle* within 200 px. It also pairs with the unit bodies, which is the only thing we actually need it for.

In a 400-unit melee blob nearly everything overlaps, which means tens of thousands of useless area↔area pairs re-tested every tick. This scales with the **square** of local density. That fits "it only got faster once ~60% died."

The same problem in miniature: `MouseDetection` is on layer 8 **and masks layer 8**, so mouse-detection rectangles monitor each other too.

**What would confirm it:** Monitors → Physics 2D → **Collision Pairs** jumps enormously when the army is clumped vs. spread out, even with nobody fighting (scenario S4 below).

**Likely fix (Inspector only):**
- `VisionRange`: layer → none, `monitorable` → off. The mask stays 1.
- `MouseDetection`: mask → none, `monitoring` → off. The layer stays 8, which the selection query uses.

### H3 — 2,000 always-on raycasts per physics tick

Each unit has 5 `RayCast2D`s (40 px) that are `enabled`, so Godot casts all of them **every physics tick for every unit** — idle, attacking, or dying included. 400 units × 5 = 2,000 ray queries per tick, each one culling through a dense crowd. Only moving units ever read them.

**What would confirm it:** the A/B toggle in Part 2 (disable the rays and compare Physics 2D time).

**Likely fix:** set `enabled = false` on the rays and call `force_raycast_update()` only inside `_obstacle_ahead()` / `_get_viable_ray()`, which only run while moving.

### H4 — Every kill during attack-move triggers a full cross-map path query

When an ATTACK_MOVE unit's target dies, it drops to IDLE. `UnitStateMachine._get_transition()` IDLE → `Commands.ATTACK_MOVE` calls `parent.recalculate_path()` **before** checking for nearby enemies. `NavigationAgent2D` recomputes the path on *every* `target_position` assignment, even to the same value. So in a melee, every kill triggers a full A* query to the far-off attack-move destination. It's usually wasted, because the very next tick the unit sees an enemy and goes ENGAGING.

Combined with H1 (each query is expensive), this could be a big hidden part of combat cost. It probably doesn't show up as one obvious line in the profiler; it's buried inside `move_along_path`.

**What would confirm it:** the path-query counter in Part 2 showing many queries per second *during combat*, when nobody is issuing commands.

**Likely fix:** in the IDLE ATTACK_MOVE/PATROL branch, check `closest_enemy()` first and only `recalculate_path()` if there's nothing to fight.

### H5 — The physics "catch-up spiral" turns slow into choppy

When a frame takes 250 ms, Godot runs extra physics ticks the next frame to catch up (up to `max_physics_steps_per_frame`, default 8). Each of those ticks is just as expensive, so the game falls further behind. That's why it feels *choppy* and not just *slow*. It also means every fix above should pay off more than its share of the profiler suggests.

**What would confirm it:** physics ticks per second dropping below 60 and/or physics ticks per rendered frame climbing above 1 (instrumentation in Part 2).

### Smaller items (not the headline, note for later)
- **Fog of War**: ~11 ms every 0.2 s timer tick (`_stamp_vision` is most of it). That's real, but it's periodic and not the main problem.
- **`AnimationController._physics_process`** calls `navigation_agent.get_next_path_position()` a second time per tick for every MOVING unit (`move_along_path` already called it). Cheap after H1 is fixed, but redundant.
- **`TileMapLayer.gd` `_use_tile_data_runtime_update()`** does `coords in terrain_layer.get_used_cells()` for every cell. That builds a full array and linearly scans it per tile, which is O(cells²) at **load time**. It doesn't affect gameplay frames, but it may make the stress map slow to load. It becomes unnecessary for this map once the navmesh is baked (H1).

---

## Part 2 — The profiling session

### Setup

1. **Add the temporary instrumentation below.** Everything goes in `maps/StressTestMap/StressTestMap.gd` (currently just `extends BaseMap`), so it only runs on the stress map. There's also one small addition to `Unit.gd`. Delete it all after the session.
2. Run from the editor with the debugger attached. Keep the **Profiler** and **Monitors** tabs open in the bottom Debugger panel.
3. In the Monitors tab, tick these so they graph:
   - **Time:** FPS, Process, Physics Process
   - **Physics 2D:** Active Objects, **Collision Pairs**, Islands
   - **Navigation 2D:** Regions, **Polygons**, Edges, Edge Connections (exact names may differ slightly in 4.6, but use whatever navigation polygon/edge counts are there)
   - **Object:** Nodes (sanity check)
4. In the Profiler, if there's an option to **profile native calls**, try one pass with it on. That splits out the `move_and_slide()` / `get_next_path_position()` cost from the GDScript functions that call them. It adds overhead, so treat its absolute numbers loosely.
5. **Profiler overhead caveat:** the script profiler itself slows GDScript down. Use the Monitors numbers and the printed stats (FPS, ticks/sec, query timing) as the "true" speed, and the Profiler as the "where is the time going" breakdown.

### Instrumentation code

**`Unit.gd`** — count every path recomputation across all units:

```gdscript
# DEBUG (profiling 2026-10-03): count path recomputations across all units.
static var debug_path_changes := 0

func _ready() -> void:
	$MultiplayerSynchronizer.set_multiplayer_authority(1)
	# Failsafe to ensure that unit doesn't automatically go to [0, 0]
	movement_target = position
	previous_movement_target = position
	
	_initialize_stats()
	
	# Connect the Animation Controller to the State Machine.
	state_machine.state_changed.connect(animation_controller._on_state_changed)
	# DEBUG (profiling 2026-10-03)
	navigation_agent.path_changed.connect(_debug_on_path_changed)

# DEBUG (profiling 2026-10-03)
func _debug_on_path_changed() -> void:
	debug_path_changes += 1
```

**`maps/StressTestMap/StressTestMap.gd`** — F9 times one path query; F10 times a burst of 200 queries; once per second, prints FPS, physics ticks, and path queries:

```gdscript
extends BaseMap

# ---- DEBUG (profiling 2026-10-03) — delete after the profiling session ----
var _debug_accum := 0.0
var _debug_last_physics_frames := 0
var _debug_last_process_frames := 0

func _process(delta: float) -> void:
	_debug_accum += delta
	if _debug_accum < 1.0:
		return
	_debug_accum = 0.0
	var physics_frames := Engine.get_physics_frames()
	var process_frames := Engine.get_process_frames()
	var physics_ticks := physics_frames - _debug_last_physics_frames
	var rendered_frames := process_frames - _debug_last_process_frames
	_debug_last_physics_frames = physics_frames
	_debug_last_process_frames = process_frames
	print("[perf] fps=%d  physics_ticks/s=%d  ticks/frame=%.2f  path_queries/s=%d  units=%d" % [
		Engine.get_frames_per_second(),
		physics_ticks,
		float(physics_ticks) / max(rendered_frames, 1),
		Unit.debug_path_changes,
		get_tree().get_nodes_in_group("Unit").size(),
	])
	Unit.debug_path_changes = 0

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	var nav_map = get_viewport().world_2d.navigation_map
	match event.keycode:
		KEY_F9:
			# Single queries: short (spawner to spawner) and long (corner to corner).
			_debug_time_path(nav_map, Vector2(400, 400), Vector2(2000, 2000), "short")
			_debug_time_path(nav_map, Vector2(100, 100), Vector2(7900, 7900), "long")
		KEY_F10:
			# Simulates the cost of a 200-unit move order landing in one tick.
			var t := Time.get_ticks_usec()
			for i in 200:
				NavigationServer2D.map_get_path(nav_map, Vector2(400, 400), Vector2(2000, 2000) + Vector2(i % 15, i / 15) * 15.0, true, 256)
			print("[nav] 200 queries: %.1f ms" % ((Time.get_ticks_usec() - t) / 1000.0))

func _debug_time_path(nav_map: RID, from: Vector2, to: Vector2, label: String) -> void:
	var t := Time.get_ticks_usec()
	var path := NavigationServer2D.map_get_path(nav_map, from, to, true, 256)
	print("[nav] %s query: %d us, %d points" % [label, Time.get_ticks_usec() - t, path.size()])
# ---- END DEBUG ----
```

Notes on the instrumentation:
- `256` is the navigation layer bitmask your agents and tiles use (`navigation_layers = 256`).
- If a query prints `0 points`, an endpoint is off the navmesh or unreachable. Nudge the coordinates.
- Press F9 a few times. The first press may include one-off setup, so record the **steady** number.
- `physics_ticks/s` should be 60. If it's below 60, the simulation itself is in slow motion. `ticks/frame` > 1 means the catch-up spiral (H5) is happening.
- `path_queries/s` counts *recomputations*. During a march with nobody clicking it should be near 0. During combat it tests H4.

### Scenarios

Run each one, and for each one record a **typical frame** and the **worst spike frame**. In the Profiler, click a frame in the graph to inspect it, and sort by time.

| # | Scenario | How | What it isolates |
|---|---|---|---|
| **S0** | Idle baseline | Load map, touch nothing for ~10 s. | Fixed costs: fog of war, the idle cost of rays and vision areas, rendering. Also record Navigation 2D **Polygons** here. |
| **S1** | Raw path cost | In S0, press F9 (×3) and F10 (×2). | **H1 directly.** Pure path-query cost, nothing else involved. |
| **S2** | Small order | Box-select 9 units, right-click far away. | H1 at small scale. Find the spike frame: is the time under `move_along_path` / `AnimationController._physics_process` (i.e., path queries)? |
| **S3** | Big order | Select all 200, right-click far away. Record the **spike** frame and a **steady marching** frame separately. | H1 (spike), then H2/H3 while a dense blob moves. |
| **S4** | Clumped, no combat | After S3, let all 200 arrive and go idle in a clump, *far from the enemy*. Wait 5 s. | **H2/H3 without combat logic.** Compare Collision Pairs and Physics 2D against S0 (same units, spread out). A big jump here points at the area/ray setup, not combat code. |
| **S5** | Full combat | Attack-move 200 into 200. Record at **clash start**, **~50% dead**, and **~80% dead**. | Everything. Watch `path_queries/s` (H4) and `ticks/frame` (H5). |

### Optional quick A/B toggles (if you have time)

These are Inspector-only and easy to revert (don't save the scene, or revert with git after). Each one directly tests a hypothesis. Rerun **S4** and **S5 clash start** after each, and note the change in Collision Pairs, Physics 2D, and FPS. Do them **one at a time** so the results don't blur together.

- **A/B-1 (H2):** In `Lizardkin.tscn`, select `VisionRange` → Collision → Layer: uncheck all; `Monitorable`: off. Units should still see and fight each other. If they *don't*, note that; it would also be a finding.
- **A/B-2 (H2, small):** `MouseDetection` → Collision → Mask: uncheck all; `Monitoring`: off. Box selection should still work.
- **A/B-3 (H3):** Select all 5 rays under `Rays` and turn `Enabled` off. Units will lose their avoidance steering, so they'll bunch up and behave worse. This is purely a cost measurement.

Don't try the navmesh bake during this session. It's a bigger change, and S1 already tells us what we need to know about H1.

---

## Part 3 — Results template (fill this in and bring it back)

```
Machine / build: (editor run? debug build?)

S0 idle:      FPS ___  Physics2D ___ms  CollisionPairs ___  NavPolygons ___  NavEdges ___
              physics_ticks/s ___  ticks/frame ___
S1 F9:        short ___us (__ pts)   long ___us (__ pts)
   F10:       200 queries ___ms (run 1)  ___ms (run 2)
S2 9 units:   spike frame ___ms; top 3 functions: ___ / ___ / ___
S3 200 units: spike frame ___ms; top 3: ___ / ___ / ___
              marching: FPS ___  Physics2D ___ms  CollisionPairs ___  path_queries/s ___
S4 clumped:   FPS ___  Physics2D ___ms  CollisionPairs ___  ticks/frame ___
S5 clash:     FPS ___  Physics2D ___ms  CollisionPairs ___  path_queries/s ___  ticks/frame ___
   ~50% dead: FPS ___  Physics2D ___ms  CollisionPairs ___  path_queries/s ___
   ~80% dead: FPS ___  Physics2D ___ms  CollisionPairs ___  path_queries/s ___

A/B-1 vision areas off:  S4 pairs ___ / Physics2D ___ms / FPS ___;  S5 pairs ___ / Physics2D ___ms / FPS ___
A/B-2 mouse areas off:   S4 pairs ___ / Physics2D ___ms
A/B-3 rays off:          S4 Physics2D ___ms / FPS ___;  S5 Physics2D ___ms / FPS ___

Anything surprising:
```

### How to read the results

| If you see… | It means… |
|---|---|
| Nav Polygons in the tens of thousands; F9 long query ≥ ~1 ms; F10 in the hundreds of ms | **H1 confirmed.** Bake the navmesh first. It's the fix for command lag. |
| Nav Polygons in the hundreds, queries in microseconds | H1 is wrong. The command spike is somewhere else, so look at what the S2/S3 spike frame actually shows. |
| Collision Pairs in S4 ≫ S0, and A/B-1 collapses it | **H2 confirmed.** This is the cheapest big win. |
| A/B-3 drops Physics 2D a lot | **H3 confirmed.** |
| `path_queries/s` is high (tens to hundreds) during S5 with no clicking | **H4 confirmed.** |
| `ticks/frame` > 1 or `physics_ticks/s` < 60 in S3/S5 | **H5 is happening**, which explains "choppy." |
| Physics 2D stays high even with A/B-1 and A/B-3 applied | The remaining cost is body↔body collisions plus vision area↔body pairs, which are inherent to the Area2D vision design. That's the signal to consider replacing per-unit `Area2D` vision with a spatial-grid lookup on a timer, which is a bigger refactor. |

---

## Part 4 — Proposed fixes (to finalize after profiling)

These are the fixes as currently understood. They'll be firmed up (or dropped) based on Part 3.

### Fix 1 (H2) — Vision/mouse area collision settings

In `Lizardkin.tscn`, `LizardkinScout.tscn`, `Deathknight.tscn`, and `Unit.tscn`:
- **VisionRange:** Collision → Layer: none. `Monitorable`: off. Mask stays 1.
- **MouseDetection:** Collision → Mask: none. `Monitoring`: off. Layer stays 8 (the box-select query in `Player._query_units_in_rectangle()` uses `collision_mask = 8` and only needs the layer).

`_on_VisionRange_body_entered` / `_exited` still fire, because those only need the area's *mask* and `monitoring`.

### Fix 2 (H3) — Rays only cast when used

Set `enabled = false` on all 5 `RayCast2D`s in each unit scene, then in `Unit.gd`:

```gdscript
func _obstacle_ahead() -> bool:
	ray_front.force_raycast_update()
	return ray_front.is_colliding()

func _get_viable_ray() -> RayCast2D:
	for ray in rays.get_children():
		ray.force_raycast_update()
		if !ray.is_colliding():
			return ray
	return null
```

`force_raycast_update()` works on disabled rays. A side benefit: the rays now use the rotation that `_move_with_avoidance()` just set this tick, instead of last tick's.

### Fix 3 (H4) — Don't repath before checking for enemies

In `UnitStateMachine._get_transition()`, replace the separate IDLE `Commands.ATTACK_MOVE:` and `Commands.PATROL:` branches with:

```gdscript
				Commands.ATTACK_MOVE, Commands.PATROL:
					var enemy = parent.closest_enemy()
					if enemy != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy)
						_set_state(State.ENGAGING)
					else:
						parent.recalculate_path()
						_set_state(State.MOVING)
```

### Fix 4 (H1) — Bake the navmesh

1. **Boulders become obstacles:** in the boulder `TileSet` (`TerrainLayer`), add a Physics Layer on a layer **no unit collides with** (e.g. layer 6) and paint a full 32×32 collision polygon on the boulder tile. It exists only so the baker can cut boulders out.
2. Add a **`NavigationRegion2D`** to the stress map. Set `navigation_layers` = 256 to match the agents. Give it a new `NavigationPolygon` with these settings:
   - `source_geometry_mode` = *Groups With Children*, and add `StressTestMapTileMap` to the group named in `source_geometry_group_name` (default `navigation_polygon_source_geometry_group`)
   - `parsed_geometry_type` = *Both*
   - `parsed_collision_mask` = layer 6 only
   - `agent_radius` ≈ 8 (units' bodies are 7.5 radius; this keeps paths off boulder corners)
3. Click **Bake NavigationPolygon**. Save the `NavigationPolygon` as its own `.tres`.
4. On the grass `TileMapLayer`, set **Navigation → Enabled: off**, or the ~60k per-tile polygons stay registered alongside the baked mesh.
5. Verify: Debug → **Visible Navigation** looks right (boulders cut out); Navigation 2D Polygons drops to hundreds; F9/F10 drop to microseconds / low ms.

Caveat: the exact way 4.6 parses TileMapLayer data during a bake isn't verified here, so step 5's visual check matters. If boulders don't get cut out, the obstruction setup in step 1 is the thing to adjust.

Longer-term: the smaller maps use the same per-tile approach and are fine at their size. If campaign maps get large, baking should become the standard map workflow.

### On the "group command" and "compiled language" ideas

- **Group commands:** one shared path for the squad, with per-unit formation offsets, is a real RTS technique. But once the navmesh is baked, 200 queries should be cheap enough that it isn't needed for *performance*. It may still be worth doing later for formation *behavior*. If some command lag remains after the bake, the simpler first step is to spread path requests over several ticks (e.g. 25 units per tick).
- **Compiled language:** pathfinding (`NavigationServer2D`) and physics are already C++. GDScript totals ~70 ms in the hot frame, and part of that is native `move_and_slide()` cost attributed to scripts. GDExtension/C# isn't the right lever until Fixes 1–4 are in and re-profiled.

---

## Part 5 — Results (2026-10-03) and what they mean

### Raw results (from the developer's session)

```
S0 idle:      FPS 60  Physics2D 0.0 ms  CollisionPairs 56474  NavPolygons 64009  NavEdges 256036
              physics_ticks/s 61  ticks/frame 1.00
S1 F9:        short 25154 us (102 pts)   long 19745 us (50 pts)
   F10:       200 queries 3762.7 ms (run 1)  2902.0 ms (run 2)
S2 9 units:   spike frame 74.59 ms; top 3: UnitStateMachine._physics_process / _get_transition / AnimationController._physics_process
S3 200 units: spike frame 146.71 ms; top 3: UnitStateMachine._physics_process / _state_logic / Unit.move_along_path
              marching: FPS 6  Physics2D 57.63 ms  CollisionPairs 51741  path_queries/s 200
S4 clumped:   FPS 13  Physics2D 97.93 ms  CollisionPairs 69743  ticks/frame 3.05
S5 clash:     Profiler struggled. Monitors: Collision Pairs 65332 -> 45810, Physics Process peak 590 ms,
              Islands 36724 -> 19597, Edge Connections 127512. [perf] log: fps 2-7 with ticks/frame pinned
              at 8.00 from the clash until ~240 units remained; back to ~60 fps by ~200 units.
              path_queries/s during combat: 0-60 (no clicking), the worst fps seconds had the most queries.
A/B toggles:  not run.
Surprise:     alt-tabbing during the session froze / "bricked" the game.
```

### Verdicts

| Hypothesis | Verdict | Evidence |
|---|---|---|
| **H1** navmesh too big | **Confirmed, and the biggest single problem.** | 64,009 polygons and 256,036 edges. **One** query costs ~20–25 ms. 200 queries cost **2.9–3.8 seconds**, which matches the freeze after a 200-unit order. The short query (102 pts) cost *more* than the long one (50 pts), so the cost tracks **the size of the whole navmesh, not the length of the path**. Cutting the polygon count is the fix, and a smarter search wouldn't be enough. |
| **H2** vision areas pair with each other | **Very likely; not A/B-proven yet.** | 56,474 collision pairs with every unit standing still at spawn. Body-to-body contact can only explain about a thousand of those (each unit touches a handful of neighbors), and rays don't create pairs. The other ~50k+ can only come from the `Area2D`s. They're cheap while nothing moves (Physics2D 0.0 ms at S0) but expensive once a dense blob moves: S3 marching 57 ms, S4 settling 98 ms. |
| **H3** always-on rays | **Not measured.** | Nothing in the data isolates it. Still a cheap change, so do it and measure. |
| **H4** repath on every kill | **Confirmed.** | 0–60 path queries/s during combat with nobody clicking. At ~25 ms each, 40–60 queries is **1–1.5 s of pathfinding**, and those were exactly the fps=2–3 seconds in the log. After the H1 fix each query becomes cheap, but the fix is still worth doing. |
| **H5** catch-up spiral | **Confirmed.** | `ticks/frame` pinned at **8.00**, which is Godot's cap (`max_physics_steps_per_frame`). The simulation stays roughly on real time (~64 ticks/s) by squeezing 8 ticks into each rendered frame, so you only see ~5–8 frames a second. That's exactly "choppy." |

Notes on the data:
- The first `[perf]` line (`physics_ticks/s=921`) comes from the map-load pause, not gameplay. Ignore it.
- S4's 13 fps was probably measured while the clump was still settling (`ticks/frame` 3.05). The S5 log shows 400 standing units at a steady 60 fps once everyone had stopped. So the cost is **dense crowds moving**, not dense crowds existing.
- S2's spike including `AnimationController._physics_process` fits H1: that function calls `get_next_path_position()`, which can be what actually runs a pending path query.

### The alt-tab freeze (separate issue, triage only)

Most likely a debugger/profiler problem, not a game bug. With 400 units the profiler sends a huge amount of per-frame function data to the editor. When the editor comes to the foreground and starts drawing that backlog, both sides can stall. To triage:
1. Repeat the alt-tab with the **Profiler stopped** (Monitors only).
2. Then repeat with the game run **without the debugger**, or from an exported debug build.

If it still freezes without the profiler, it's game-side and gets its own investigation. Note what "bricked" means in that case: frozen forever, or recovers after a while?

---

## Part 6 — Concrete fixes, in order

Do these one at a time and re-run the Part 2 scenarios after each (keep the debug instrumentation until the end). That way each fix's payoff is measured, not assumed.

### Fix A (H1) — Bake one merged navmesh at map load

All four maps' walkable layers use `maps/templates/TileMapLayer.gd`, so fixing it there fixes every map. The idea:
- Turn off per-tile navigation on the layer.
- Walk the grid once:
  - Merge each **row's run of full-square walkable tiles into one rectangle**.
  - Add partial tiles (ExpeditionBridge's shorelines) using their real polygons.
  - Skip cells covered by `TerrainLayer` (boulders), the same rule the old `_tile_data_runtime_update` used.
- Bake once into a single `NavigationRegion2D`.

On the stress map this turns ~64k tiles into a few hundred to a couple thousand rectangles before baking. The baked result should be hundreds of polygons.

This **replaces the whole file**. The old `_use_tile_data_runtime_update` / `_tile_data_runtime_update` pair is no longer needed, which also removes their O(cells²) load-time cost.

```gdscript
extends TileMapLayer

@onready var terrain_layer = $"../TerrainLayer"

# Per-tile navigation makes one navmesh polygon per tile (~64k on StressTestMap),
# and every path query pays for all of them (~25 ms each). Instead, merge the
# walkable tiles and bake a single navmesh once at load.
# 0.0 matches the old per-tile behaviour. Raising it (e.g. 8.0, the Lizardkin
# body radius) keeps paths off boulder corners, but check ExpeditionBridge's
# bridge still has navmesh across it if you do.
const NAV_AGENT_RADIUS := 0.0

func _ready() -> void:
	navigation_enabled = false
	_bake_navigation()

func _bake_navigation() -> void:
	var start_msec := Time.get_ticks_msec()
	var half := Vector2(tile_set.tile_size) / 2.0

	# Cells covered by terrain (boulders) are never walkable.
	var blocked := {}
	for cell in terrain_layer.get_used_cells():
		blocked[cell] = true

	var source := NavigationMeshSourceGeometryData2D.new()
	var rect := get_used_rect()
	for y in range(rect.position.y, rect.end.y):
		var run_start := -1
		# Loop one past the end so the last run in the row always gets closed.
		for x in range(rect.position.x, rect.end.x + 1):
			var cell := Vector2i(x, y)
			var nav_poly: NavigationPolygon = null
			if x < rect.end.x and not blocked.has(cell):
				var data := get_cell_tile_data(cell)
				if data:
					nav_poly = data.get_navigation_polygon(0)
			if nav_poly != null and _is_full_tile(nav_poly, half):
				if run_start == -1:
					run_start = x
				continue
			# The run of full tiles (if any) ended here: add it as one rectangle.
			if run_start != -1:
				_add_run(source, Vector2i(run_start, y), x - run_start, half)
				run_start = -1
			# Partial tiles (shorelines, bridge edges) keep their exact shape.
			if nav_poly != null:
				_add_tile_polygons(source, cell, nav_poly)

	var nav_polygon := NavigationPolygon.new()
	nav_polygon.agent_radius = NAV_AGENT_RADIUS
	NavigationServer2D.bake_from_source_geometry_data(nav_polygon, source)

	var region := NavigationRegion2D.new()
	region.navigation_layers = tile_set.get_navigation_layer_layers(0)
	region.navigation_polygon = nav_polygon
	add_child(region)
	print("[nav] %s: baked %d polygons in %d ms" % [get_parent().name, nav_polygon.get_polygon_count(), Time.get_ticks_msec() - start_msec])

func _is_full_tile(nav_poly: NavigationPolygon, half: Vector2) -> bool:
	# True for the plain square tile polygon (corners at +/- half a tile).
	var vertices := nav_poly.get_vertices()
	if vertices.size() != 4:
		return false
	for vertex in vertices:
		if not (is_equal_approx(absf(vertex.x), half.x) and is_equal_approx(absf(vertex.y), half.y)):
			return false
	return true

func _add_run(source: NavigationMeshSourceGeometryData2D, first_cell: Vector2i, length: int, half: Vector2) -> void:
	var top_left := map_to_local(first_cell) - half
	var size := Vector2(length * half.x * 2.0, half.y * 2.0)
	source.add_traversable_outline(PackedVector2Array([
		top_left,
		top_left + Vector2(size.x, 0.0),
		top_left + size,
		top_left + Vector2(0.0, size.y),
	]))

func _add_tile_polygons(source: NavigationMeshSourceGeometryData2D, cell: Vector2i, nav_poly: NavigationPolygon) -> void:
	var center := map_to_local(cell)
	var vertices := nav_poly.get_vertices()
	for i in nav_poly.get_polygon_count():
		var outline := PackedVector2Array()
		for index in nav_poly.get_polygon(i):
			outline.append(center + vertices[index])
		source.add_traversable_outline(outline)
```

**Verify:**
1. The `[nav] ... baked N polygons in M ms` print shows N in the hundreds/low thousands for StressTestMap. M is a one-time load cost and should be well under a second (if it isn't, note it).
2. Monitors → Navigation 2D → Polygons matches. If it's still ~64k, per-tile navigation is still on.
3. F9 drops from ~20,000 µs to tens or hundreds of µs, and F10 from ~3,000 ms to single-digit or low double-digit ms.
4. **Debug → Visible Navigation** on **every** map, especially ExpeditionBridge: the navmesh covers grass and the bridge, and has holes at boulders and water. If a partial tile looks mirrored or misplaced, it's probably a flipped/rotated tile; the code doesn't apply tile flips. Flag it and we'll handle it.
5. Order 9 and then 200 units. The half-second pause should be gone, and the 200-unit freeze mostly gone.

### Fix B (H2) — Stop vision/mouse areas from pairing with each other

Inspector only. Do it in `Lizardkin.tscn`, `LizardkinScout.tscn`, `Deathknight.tscn`, and `Unit.tscn`:
- **VisionRange:** Collision → Layer: uncheck all. `Monitorable`: off. The mask stays 1.
- **MouseDetection:** Collision → Mask: uncheck all. `Monitoring`: off. The layer stays 8.

**Verify:**
- S0 Collision Pairs drops from ~56k by a large factor. What remains should mostly be vision-area-to-unit-body pairs, which the design actually needs.
- Units still auto-acquire and fight (`_on_VisionRange_body_entered` still fires).
- Box selection still works.
- Fog of war still reveals enemies (it reads `units_in_vision_range`).

### Fix C (H4) — Check for enemies before repathing

In `UnitStateMachine._get_transition()`, replace the separate IDLE `Commands.ATTACK_MOVE:` and `Commands.PATROL:` branches with:

```gdscript
				Commands.ATTACK_MOVE, Commands.PATROL:
					var enemy = parent.closest_enemy()
					if enemy != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy)
						_set_state(State.ENGAGING)
					else:
						parent.recalculate_path()
						_set_state(State.MOVING)
```

**Verify:** `path_queries/s` during S5 drops toward 0 while the armies are locked in melee, then rises a little as survivors finish fights and resume the march.

### Fix D (H3) — Rays only cast when they're read

Set `Enabled` off on all 5 `RayCast2D`s under `Rays` in each unit scene, then in `Unit.gd`:

```gdscript
func _obstacle_ahead() -> bool:
	ray_front.force_raycast_update()
	return ray_front.is_colliding()

func _get_viable_ray() -> RayCast2D:
	for ray in rays.get_children():
		ray.force_raycast_update()
		if !ray.is_colliding():
			return ray
	return null
```

**Verify:** units still steer around idle/attacking units the same way. Physics2D in S3 marching and S5 drops by some amount; record how much.

### After A–D: re-profile, then decide

Re-run S0–S5 and fill in a fresh copy of the Part 3 template. What would come next depends on what's left:
- **Still choppy in S5 with low pair counts and cheap paths:** the remaining cost is bodies colliding in a dense blob plus vision-area-to-body pairs. The next step would be replacing per-unit `Area2D` vision with a timer-driven spatial-grid lookup. That's a bigger refactor, so only do it if the numbers say so.
- **`AnimationController._physics_process` still notable:** cache the next path position from `move_along_path()` instead of asking the agent twice per tick.
- **Fog of War's ~11 ms per 0.2 s tick** becomes the next visible hitch once the big costs are gone.
- **Lowering `physics/common/max_physics_steps_per_frame`** (default 8) trades choppiness for slow motion under load. It's a mitigation, not a fix. Only consider it for the demo if a worst case remains.

---

## Part 7 — Round 2 results (2026-10-04) and next steps

### Results after Fixes A–D
- **Fix A:** StressTestMap bakes to **1 polygon** (80 ms). That's correct: the stress map's `TerrainLayer` has no painted tiles, so the whole map is one open rectangle. Its 508 edges are just collinear vertices left over from the row merging (252 rows × 2 sides + 4 corners). They're harmless. ExpeditionBridge bakes to 1,426 polygons (113 ms).
- **Fix B:** idle collision pairs went from 56,474 to **26,250**.
- **S5:** the slow stretch went from ~30 s at 2–7 fps to ~8 s at 4–8 fps, plus a short ~13 fps dip. The 200-unit order no longer freezes. Path queries have no measurable cost anymore.
- **Peak frame:** Physics 2D 80 ms; `Unit._move_with_avoidance` **75 ms over 164 calls (~0.46 ms each)**; collision pairs peak at 42k; islands peak at 27k.

### What's left
1. **Moving through a dense crowd.** `_move_with_avoidance` is `move_and_slide()` (up to 4 slide iterations against many touching neighbours) plus 1–5 forced raycasts.
2. **Vision area ↔ unit body pairs** (the ~26k idle pairs that remain). Every moving unit, and every moving vision circle, has to re-pair against everything within 100 px. That's inherent to `Area2D` vision.

### Candidate next round (to be specced)
| # | Change | Size | Notes |
|---|---|---|---|
| 1 | Physics at 30 Hz + 2D physics interpolation | Project settings only | Roughly halves all physics cost; visuals stay smooth. Easiest A/B. Watch camera jitter and teleports. |
| 2 | Replace monitoring `VisionRange` with timed, staggered `intersect_shape` queries (e.g. every 0.2 s) | Medium refactor of `Unit.gd` vision + FogOfWar's `units_in_vision_range` | Removes the ~26–42k area pairs. Scales to ranged-unit target acquisition. A custom spatial grid is the step after, if needed. |
| 3 | Melee crowding: units blocked by allies stop pushing / retarget; lower `max_slides` | Small–medium | Cuts `move_and_slide` work in the blob; also a gameplay improvement. |
| 4 | Throttle `closest_enemy()` scans; Fog of War incremental work | Small | Lower priority. |

### ExpeditionBridge regression (open)
After Fix A, clicking directly on a bridge doesn't make units cross; they still cross in roundabout ways.

What was checked against the tile data:
- The bridge tiles (grey minimap colour) all have navigation polygons: deck `4:8` (full square), railings `6:3`/`7:3`, edges `4:7`/`4:9`, and the end pieces.
- No tile uses flips/alternatives.
- `TerrainLayer` is empty on this map.

So the *input* to the bake should match the old per-tile geometry, which points at the bake step (or something non-geometric). Diagnostics are pending:
1. **Debug → Visible Navigation:** is the bridge deck covered?
2. **Output panel:** any errors or warnings at load?
3. **Confirm the old behaviour:** temporarily skip `_bake_navigation()` and leave `navigation_enabled` on, and check the bridge works the old way.

---

## Part 8 — Round 3 changes (2026-10-04)

Apply **one at a time** in this order and re-profile between them.

### 8.0 — ExpeditionBridge regression: diagnosis + fix

**Diagnosis.** The dev confirmed the baked navmesh covers the bridge, but the whole map is made of long, thin triangles, and pathing over them is erratic. With the bake disabled (per-tile squares), pathing is fine.

The culprit is the agents' **`path_postprocessing = 1` (Edge Centered)** in `Lizardkin.tscn`, `LizardkinScout.tscn`, and `Deathknight.tscn`. Edge Centered puts a waypoint at the **midpoint of every polygon edge** the path crosses:
- On 32 px tile squares, those midpoints sit near the straight line, so paths look fine.
- On a long sliver triangle, an edge midpoint can be hundreds of pixels off to the side, so the unit zig-zags.
- Clicking the bridge deck can send the unit to a far-off midpoint first.

The default, **Corridorfunnel**, pulls the path tight through the same polygons, so polygon shape stops mattering.

**Fix:**
1. In each of `Lizardkin.tscn`, `LizardkinScout.tscn`, `Deathknight.tscn`: `NavigationAgent2D` → Pathfinding → **Path Postprocessing = Corridorfunnel**. (`Unit.tscn` already uses the default.)
2. In `maps/templates/TileMapLayer.gd`: `const NAV_AGENT_RADIUS := 8.0`.
   - Corridor funnel hugs corners tightly. That's probably why Edge Centered was picked originally: on tile squares it kept units off corners.
   - Baking with an agent radius about the size of the unit body (7.5) builds that clearance into the navmesh instead.
   - One-tile-wide passages (32 px) stay passable: 16 px remain after shrinking 8 px from each side.

**Verify:** on ExpeditionBridge, click directly on bridge decks, across bridges, and along shorelines. Visible Navigation should show the navmesh pulled back ~8 px from water.

**Fallback if paths still look off:** bake in chunks (e.g. 8×8 tiles per `NavigationRegion2D`). That caps how long any polygon can be. Regions join through Godot's edge connections. Only build this if needed.

### 8.1 — 30 Hz physics + physics interpolation (settings only)

Project → Project Settings → turn on **Advanced Settings** (toggle, top right):
- **Physics → Common → Physics Ticks per Second:** `60` → `30`
- **Physics → Common → Physics Interpolation:** On
- Leave **Max Physics Steps per Frame** at 8.

Things to watch:
- **Camera jitter.** `Camera.gd` moves the camera in input/process code, not physics. If panning stutters, select the `Camera2D` → Inspector → Node → **Physics Interpolation → Mode: Off**. Do the same for `SelectDraw` or any other node moved outside physics that looks laggy.
- **Teleports.** If a unit visibly slides in from somewhere when spawned or loaded, call `reset_physics_interpolation()` right after setting its position.
- **Gameplay sanity.** Per-tick steps grow: 3.3 px for 100 px/s units, 5.3 px for the 160 px/s Scout. `target_max` (6) and `target_desired_distance` (5) still exceed that, so arrival checks hold. Check that the Scout still stops cleanly.
- The `[perf]` print should now show `physics_ticks/s` ≈ 30.

### 8.2 — Vision on a timer instead of always-on `Area2D`s

Each unit runs a circle `intersect_shape` query every 0.2 s, staggered randomly so they don't all scan on the same tick. The query rebuilds `possible_targets` and `units_in_vision_range`, which `closest_enemy()` and FogOfWar already read, so nothing downstream changes. This removes all vision area pairs from the physics engine.

**Scene changes:** delete the **`VisionRange`** node (and its child) from `Unit.tscn`, `Lizardkin.tscn`, `LizardkinScout.tscn`, `Deathknight.tscn`. Deleting it in the editor also removes its two signal connections.

**`Unit.gd` changes:**

1. Remove `@onready var vision_range_collision = $VisionRange/VisionCollision`.
2. Add these next to the other combat variables:

```gdscript
# Vision is polled on a timer rather than monitored by an Area2D: in dense
# armies, always-on vision areas created tens of thousands of physics pairs.
const VISION_SCAN_INTERVAL := 0.2
# Large enough for a Scout (425 vision) looking into a 400-unit blob.
const VISION_MAX_RESULTS := 256
var _vision_query: PhysicsShapeQueryParameters2D
var _vision_scan_cooldown := 0.0
```

3. Replace `_initialize_stats()`:

```gdscript
func _initialize_stats():
	movement_speed = stats.movement_speed
	attack_range = stats.attack_range
	damage = stats.damage
	score_bounty = stats.score_bounty
	health_component.initialize_healthbar(stats.max_health)
	_initialize_vision_query()

func _initialize_vision_query() -> void:
	var vision_shape := CircleShape2D.new()
	vision_shape.radius = stats.vision_range
	_vision_query = PhysicsShapeQueryParameters2D.new()
	_vision_query.shape = vision_shape
	_vision_query.collide_with_bodies = true
	_vision_query.collide_with_areas = false
	# Unit bodies live on layer 1.
	_vision_query.collision_mask = 1
	_vision_query.exclude = [get_rid()]
	# Stagger units so they don't all scan on the same physics tick.
	_vision_scan_cooldown = randf() * VISION_SCAN_INTERVAL
```

4. Add a physics tick to `Unit` (it doesn't have one yet):

```gdscript
func _physics_process(delta: float) -> void:
	_vision_scan_cooldown -= delta
	if _vision_scan_cooldown <= 0.0:
		_vision_scan_cooldown += VISION_SCAN_INTERVAL
		_scan_vision()

func _scan_vision() -> void:
	_vision_query.transform = Transform2D(0.0, global_position)
	var results := get_world_2d().direct_space_state.intersect_shape(_vision_query, VISION_MAX_RESULTS)
	possible_targets.clear()
	units_in_vision_range.clear()
	for result in results:
		var body = result.collider
		if body == null or not body.is_in_group("Unit"):
			continue
		# NOTE: This is checking for the Player node's identity, not
		# team identity. This will have to change for Co-Op mode.
		if body.unit_owner != unit_owner:
			possible_targets.append(body)
		units_in_vision_range.append(body)
```

5. Delete `_on_VisionRange_body_entered()` and `_on_VisionRange_body_exited()`.

6. Replace `closest_enemy()`. Dying units must now be skipped explicitly: before, disabling their collision shape fired `body_exited` immediately; now they can linger in `possible_targets` until the next scan (≤ 0.2 s).

```gdscript
func closest_enemy():
	var closest = null
	var closest_distance := INF
	for target in possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var distance := position.distance_squared_to(target.position)
		if distance < closest_distance:
			closest_distance = distance
			closest = target
	return closest
```

**Behaviour change:** units notice enemies up to 0.2 s later than before. Units no longer count themselves in `units_in_vision_range` (they used to). FogOfWar only uses it to reveal enemies, so that's harmless. Lower `VISION_SCAN_INTERVAL` to 0.1 if reactions feel sluggish.

**Verify:**
- S0 collision pairs should fall to roughly the number of touching units (low thousands at most).
- Units still auto-acquire, attack-move still stops to fight, and Fog of War still reveals and hides enemies correctly.
- Scouts still reveal at long range.

### 8.3 — Melee crowding

Two changes. Both reduce `move_and_slide()` grinding in the blob, and both make the fighting look better.

**(a) Retarget to the closest enemy while engaging.** At the moment a unit locks onto whatever enemy was closest when it started engaging, then pushes through the crowd to reach it. In `UnitStateMachine._get_transition()`, replace the whole `State.ENGAGING:` branch:

```gdscript
		State.ENGAGING:
			if not parent.has_valid_attack_target():
				_set_state(State.IDLE)
			elif parent.attack_target.get_ref().is_dying():
				_set_state(State.IDLE)
				parent.attack_target = null
			else:
				var closest = parent.closest_enemy()
				if closest != null and closest.position.distance_to(parent.position) < parent.attack_range:
					parent.attack_target = weakref(closest)
					_set_state(State.ATTACKING)
				elif closest != null and closest != parent.attack_target.get_ref():
					# Chase whoever is closest now, not whoever was closest when we
					# engaged; in a crowd the original target is often behind a wall
					# of other units.
					# NOTE: Once explicit right-click attack orders exist, skip this
					# retarget for them.
					parent.attack_target = weakref(closest)
```

(This also folds `closest_enemy_within_range()` into one `closest_enemy()` scan per tick.)

**(b) Blocked units pause instead of grinding.** In `Unit.gd`, add these variables next to the others:

```gdscript
# Melee crowding: an engaging unit pinned behind other units stops pushing for
# a moment instead of running move_and_slide() into the crowd every tick.
const BLOCKED_PROGRESS_RATIO := 0.25 # Moved less than 25% of the intended step.
const BLOCKED_TIME_LIMIT := 0.2 # Seconds of being blocked before pausing.
const BLOCKED_WAIT_TIME := 0.3 # Seconds to pause before trying again.
var _blocked_time := 0.0
var _blocked_wait := 0.0
```

and replace `move_to_target()`:

```gdscript
# Not to be confused with "move_along_path", "move_to_target" is for moving
# toward targets to attack.
func move_to_target(target_position: Vector2):
	var delta := get_physics_process_delta_time()
	if _blocked_wait > 0.0:
		_blocked_wait -= delta
		velocity = Vector2.ZERO
		return
	velocity = position.direction_to(target_position) * movement_speed
	var start_position := position
	_move_with_avoidance()
	var intended_step := movement_speed * delta
	if position.distance_to(start_position) < intended_step * BLOCKED_PROGRESS_RATIO:
		_blocked_time += delta
		if _blocked_time >= BLOCKED_TIME_LIMIT:
			_blocked_time = 0.0
			_blocked_wait = BLOCKED_WAIT_TIME
	else:
		_blocked_time = 0.0
```

A paused unit keeps its walk animation and its target. Thanks to (a), it switches to an enemy that comes into range, because the ENGAGING transition still runs every tick.

**(c) Optional Inspector A/B:** on each unit's root `CharacterBody2D`, lower **Max Slides** from 4 to 2. That's fewer collision-resolution passes per `move_and_slide()`. Units may slide along each other a little less smoothly, so keep it only if the profile shows a real gain.

**Verify:**
- In the S5 peak frame, `_move_with_avoidance` drops well below the 75 ms it measured in round 2.
- In combat, the back ranks wait their turn or fan out to the nearest enemy instead of jittering into the backs of their own front line.

---

## Part 9 — Status after 8.0 + 8.1 (2026-10-04)

- **8.0:** ExpeditionBridge pathing works again with Corridorfunnel and an agent radius of 8.
- **8.1:** at 30 Hz with interpolation, a 200v200 battle runs with **zero stuttering**.
- **Still to apply:** 8.2 (vision timer) and 8.3 (melee crowding). Record a fresh S0/S3/S5 baseline *before* applying them. The game now feels smooth, so only the profiler numbers can show what 8.2/8.3 add.

### Upcoming features that will need performance work
- **Buildings change the navmesh.** Placing or destroying a building means re-baking. A full-map bake costs 80–113 ms, which would be a visible hitch every time. The likely answer is the chunked baking from 8.0's fallback: one region per chunk, and only the chunks under a building get re-baked.
- **Ranged units:** target acquisition can reuse the 8.2 vision scan. Keep projectiles as lightweight script-moved nodes (or pooled), not physics bodies or per-projectile `Area2D`s.
- **The stress map has no obstacles** (its `TerrainLayer` is empty). Paint some boulder fields so path quality and cost get tested too.
- **Find the new ceiling:** try 300v300 or 400v400 to see where it breaks now.
- **Multiplayer (Phase 8):** each unit has a `MultiplayerSynchronizer` replicating position, so with hundreds of units bandwidth becomes the next bottleneck.
- **Smaller items still open:** Fog of War incremental work; `AnimationController` calling `get_next_path_position()` a second time; throttling `closest_enemy()`; debug cleanup before the demo build.

### 8.3 on hold (2026-10-04)
The dev described the real melee behaviour. Two armies crash into two static lines. Units one layer back push in vain at a target they can't reach and never detour around their own front line: StarCraft 1-like, where the goal is StarCraft II-like flowing around the line. As written, 8.3 doesn't fix that:
- **(a)** retargets to the *closest* enemy, which for a back-rank unit is still across the line.
- **(b)** makes blocked units wait instead of going around.

Both would cut CPU but keep the SC1 look. Replace 8.3 with a small crowd-behaviour feature (to be specced):
1. **Slot-aware targeting:** each unit counts how many attackers have it as their target. Target choice is distance plus a penalty when that target is "full", so back ranks spread along the line and wrap the flanks.
2. **Flank when blocked:** reuse 8.3(b)'s blocked detection, but sidestep toward the side with fewer allies (using the 8.2 vision lists) instead of pausing.
3. **Later, if needed:** `NavigationAgent2D` RVO avoidance.
Apply 8.2 as-is in the meantime.

---

## Part 10 — Melee crowd behaviour (replaces 8.3) — 2026-10-04

**Goal:** the back ranks of a melee army flow around their own front line (StarCraft II-style) instead of piling up behind it. **Apply 8.2 first.** This relies on its vision lists and on `closest_enemy()` skipping dying units.

**How it works:**
1. **Attacker counting.** Every unit tracks `attackers_count`: how many units currently have it as their `attack_target`. A property setter on `attack_target` keeps the count correct at every assignment site automatically.
2. **Slot-aware targeting.** `best_enemy()` scores each visible enemy as distance plus a penalty once it already has `MELEE_SLOTS` attackers. Units choose targets with this, and units in ENGAGING re-evaluate every tick. A margin prevents them flip-flopping between targets.
3. **Sidestep when blocked.** If an ENGAGING unit makes less than 25% of its intended progress for 0.2 s, it moves mostly sideways for 0.5 s, toward the side with fewer nearby allies. If it's blocked again mid-sidestep, it tries the other side.

### `Unit.gd`

**1.** Replace `var attack_target = null` with:

```gdscript
# Every assignment goes through this setter so the target's attackers_count
# stays correct, no matter which code path sets or clears it.
var attack_target = null:
	set(value):
		if attack_target != null:
			var old_target = attack_target.get_ref()
			if old_target != null:
				old_target.attackers_count -= 1
		attack_target = value
		if attack_target != null:
			var new_target = attack_target.get_ref()
			if new_target != null:
				new_target.attackers_count += 1
```

**2.** Add these with the other combat variables:

```gdscript
# --- Melee crowd behaviour ---
# How many melee attackers fit around one target before it counts as "full".
# NOTE: Ranged units (future) should probably skip the slot penalty.
const MELEE_SLOTS := 4
# A full target scores this many pixels "farther away" per extra attacker, so
# back ranks pick open enemies along the line and on the flanks instead.
const FULL_TARGET_PENALTY := 48.0
# Only switch targets when the new one scores at least this much better.
const RETARGET_MARGIN := 16.0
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

# How many units currently have this unit as their attack_target.
var attackers_count := 0
var _blocked_time := 0.0
var _sidestep_time_left := 0.0
var _sidestep_side := 1.0
```

**3.** Release the target when the unit leaves the tree, so its target's count doesn't stay inflated:

```gdscript
func _exit_tree() -> void:
	attack_target = null
```

**4.** Add the targeting functions (next to `closest_enemy()`):

```gdscript
# Like closest_enemy(), but avoids enemies that already have a full ring of
# melee attackers, so units spread along the front instead of queueing.
func best_enemy():
	var best = null
	var best_score := INF
	for target in possible_targets:
		if not is_instance_valid(target) or target.is_dying():
			continue
		var score := _target_score(target)
		if score < best_score:
			best_score = score
			best = target
	return best

func _target_score(target) -> float:
	var score := position.distance_to(target.position)
	var attackers: int = target.attackers_count
	# Don't count ourselves as crowding our own target.
	if attack_target != null and attack_target.get_ref() == target:
		attackers -= 1
	if attackers >= MELEE_SLOTS:
		score += FULL_TARGET_PENALTY * (attackers - MELEE_SLOTS + 1)
	return score

# Called every tick while ENGAGING: switch to a better (less crowded / closer)
# enemy if there is one, with a margin so units don't flip-flop.
func reconsider_attack_target() -> void:
	var current = attack_target.get_ref() if attack_target != null else null
	var best = best_enemy()
	if best == null or best == current:
		return
	if current == null or _target_score(best) < _target_score(current) - RETARGET_MARGIN:
		attack_target = weakref(best)
```

**5.** Replace `move_to_target()`, and add the two helpers below it:

```gdscript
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
	for unit in units_in_vision_range:
		if not is_instance_valid(unit) or unit.unit_owner != unit_owner:
			continue
		var offset: Vector2 = unit.position - position
		if offset.length_squared() > radius_squared:
			continue
		balance += 1 if sideways.dot(offset) > 0.0 else -1
	if balance == 0:
		return 1.0 if randf() < 0.5 else -1.0
	return -1.0 if balance > 0 else 1.0
```

### `UnitStateMachine.gd`

**6.** A new order drops the current target. Otherwise a unit walking away still counts as one of its old target's attackers. Add the first line of `_execute_command()`:

```gdscript
func _execute_command(issued_command: Dictionary):
	parent.attack_target = null
	active_command = issued_command
	match issued_command.type:
		# ... unchanged ...
```

**7.** A dying unit releases its target. In `set_dying_state()`, add after `_set_state(State.DYING)`:

```gdscript
	parent.attack_target = null
```

**8.** Replace `_get_transition()`. Target picks use `best_enemy()`; ENGAGING still attacks whatever is in range, otherwise it reconsiders its target. HOLD still uses the closest enemy in range. The old commented-out blocks are dropped here; keep them if you want the history.

```gdscript
func _get_transition():
	match state:
		State.IDLE:
			match active_command_type:
				Commands.HOLD:
					var enemy_in_range = parent.closest_enemy_within_range()
					if enemy_in_range != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy_in_range)
						_set_state(State.ATTACKING)
				Commands.ATTACK_MOVE, Commands.PATROL:
					var enemy = parent.best_enemy()
					if enemy != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy)
						_set_state(State.ENGAGING)
					else:
						parent.recalculate_path()
						_set_state(State.MOVING)
				Commands.NONE:
					var enemy = parent.best_enemy()
					if enemy != null and parent.stats.can_attack:
						parent.attack_target = weakref(enemy)
						_set_state(State.ENGAGING)

		State.MOVING:
			var enemy = parent.best_enemy() if (active_command_type == Commands.ATTACK_MOVE or active_command_type == Commands.PATROL) else null
			if enemy != null and parent.stats.can_attack:
				parent.attack_target = weakref(enemy)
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
			if not parent.has_valid_attack_target():
				_set_state(State.IDLE)
			elif parent.attack_target.get_ref().is_dying():
				_set_state(State.IDLE)
				parent.attack_target = null
			else:
				var enemy_in_range = parent.closest_enemy_within_range()
				if enemy_in_range != null:
					parent.attack_target = weakref(enemy_in_range)
					_set_state(State.ATTACKING)
				else:
					# NOTE: Once explicit right-click attack orders exist, skip this
					# for them so a player-chosen target sticks.
					parent.reconsider_attack_target()

		State.ATTACKING:
			if parent.has_valid_attack_target():
				if parent.attack_target.get_ref().is_dying():
					_set_state(State.IDLE)
					parent.attack_target = null

		State.DYING:
			pass
```

### Tuning and verification
- **Watch a 200v200 melee clash from above.** The back ranks should spread along the line and curl around its ends instead of stacking up behind it.
- **If units flank too eagerly** (they leave enemies right in front of them to run around): raise `MELEE_SLOTS` to 5–6 or lower `FULL_TARGET_PENALTY`.
- **If they still stack up:** lower `MELEE_SLOTS` to 3, raise `SIDESTEP_TIME` to 0.8, or lower `SIDESTEP_FORWARD_BIAS` to 0.1.
- **If units twitch between targets:** raise `RETARGET_MARGIN` to 32.
- **Sanity check:** temporarily `print(attackers_count)` on a unit in a 1v3 fight. It should read 3 while all three engage it, and drop back as they die or get new orders. It should never go negative.
- **Profile:** `_move_with_avoidance` in the S5 peak frame should drop, because blocked units stop grinding.
- **Known limitation:** this steers locally. It handles going around the ends of a line, but not long detours around terrain. If that's ever needed, the next tool is `NavigationAgent2D` RVO avoidance or routing blocked units over the navmesh.

---

## Side note — Multiplayer double-damage fix (unrelated to optimization; parked here so it isn't forgotten)

**Bug (likely, pre-existing):**
- `Unit.deal_damage()` runs on every peer, because every peer plays the attack animation and its method track.
- It has no authority check, and `HealthComponent.receive_damage` is an `any_peer`, `call_local` RPC.
- So each player's copy of an attacking unit sends its own damage, which likely means **double damage in a 2-player game**. Divergent targeting between peers can also send that damage to *different* enemies.

**Check:** 1v1 Lizardkin in multiplayer. At 65 HP and 12 damage, a kill should take **6 hits**; about 3 hits means the bug is real. Run it before and after the fix.

**Fix (decided 2026-10-04: make it regardless):** in `Unit.gd`:

```gdscript
func deal_damage() -> void:
	# NOTE: Damage is dealt via Method Track in the AnimationPlayer.
	# Every peer plays the attack animation, but only the host applies damage,
	# the same way only the host declares deaths.
	if not is_multiplayer_authority():
		return
	if attack_target:
		if attack_target.get_ref():
			attack_target.get_ref().set_last_attacker_team(unit_owner.team if unit_owner else null)
			attack_target.get_ref().health_component.receive_damage.rpc(damage)
```

- **Single-player is unaffected:** with no network peer, every node counts as its own authority.
- **Multiplayer:** the host alone deals damage, and the RPC applies it on every peer exactly once. `last_attacker_team` is now set on the same machine that hands out kill bounties.

**Optional hardening:** in `HealthComponent.gd`, change `receive_damage`'s annotation to `@rpc("authority", "call_local", "reliable")`, so only the host can send damage. This is `general_feedback.md` item 11; nothing else calls `receive_damage`.

**Side effect:** if a client's local sim shows a unit swinging at a different enemy than the host's sim, that swing does no damage on the client's screen. Health stays consistent everywhere.
