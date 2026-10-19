# First Playtest Findings & Fixes (2026-07-13)

**Status:** Findings from the first real playtest of `StressTestMap` at ~200v200, after adding a `NavigationRegion2D`/navmesh (a deliberate deviation from `stress_test_map.md`'s decision 4 to defer navmesh — turns out it wasn't optional, see Finding 1a). Two of the findings below are genuine correctness bugs, exposed by scale rather than caused by it — they were always present, just never triggered at the unit counts tested before. One is a rendering-resource question tied to map size. Three more are confirmed-still-applicable low-effort optimization wins pulled from `scaling_architecture_notes.md`'s existing ranked list (re-verified against current code today, not assumed from that doc).
**Phase:** Phase 5, direct continuation of `stress_test_map.md`.
**Relates to:** `stress_test_map.md` (the map this playtest exercised), `scaling_architecture_notes.md` (Hurdles 2/3/4 — the three optimizations below are pulled from there, Hurdle 6 — corrected by Finding 1a), `known_bugs_and_debt` memory (Findings 2 and 3 added there as newly confirmed bugs).

---

## Summary

| # | Finding | Type | Fix effort | Where |
|---|---|---|---|---|
| 1 | Rendering/RID exhaustion crash at a 600×400-tile map | Rendering, map-size dependent | One test needed to confirm cause | Likely nav debug draw, not real navmesh data |
| 2 | ~160/200 units silently abandon an attack-move order early | **Correctness bug** | Small, localized | `Unit.gd:149-160`, `UnitStateMachine.gd:190-195` |
| 3 | Box-selecting 200 units leaves some unselected | **Correctness bug** | Small, localized | `Player.gd:158-179`, `Unit.tscn` (Area2D collision layers) |
| 4 | Health bars render unconditionally | Optimization, free | Trivial | `HealthComponent.gd`, `Unit.gd` |
| 5 | `closest_enemy()` re-sorts from scratch every physics tick | Optimization | Small | `Unit.gd:213-225` |
| 6 | `movement_group` is a linear-scan `Array` | Optimization | Small | `Player.gd:135-136`, `Unit.gd:149-160` |

Findings 2, 5, and 6 all touch the same handful of functions in `Unit.gd`/`Player.gd` — see "Suggested Order of Operations" at the bottom for how to sequence them without making any single change hard to verify in isolation.

---

## 1. Rendering/RID exhaustion at a 600×400-tile map

**Symptom:** Loading a 600×400-tile map (32px tiles → ~19,200×12,800px) with the navmesh active threw a cascade of rendering-device errors (`_allocate_rid: Element limit reached`, `vertex_array_create`, `draw_list_bind_vertex_array`/`draw_list_draw` vertex-format mismatches), eventually hitting Godot's "too many errors" throttle. This happened even just loading the map with no units, and got worse issuing a group attack command. Shrinking the map to 252×252 tiles resolved all of these errors outright — no other change.

**Root cause hypothesis:** these are `RenderingDevice` errors (`servers/rendering/rendering_device.cpp`), the layer that also draws debug overlays — not errors from `NavigationServer2D`'s actual pathfinding computation. `TileMapLayer.gd`'s `_tile_data_runtime_update()` (`kobolds_rts/maps/templates/TileMapLayer.gd:10-11`) bakes a navigation polygon per non-obstacle tile. At 600×400 tiles that's up to 240,000 individually-baked nav polygons. If Godot's navigation debug visualization is active (Project Settings → Debug → Navigation, and/or it's on by default when running from the editor), each of those polygons gets its own debug mesh — a separate vertex buffer/RID. That is very plausibly what's exhausting the RID pool, not the navmesh data itself, which is exactly why simply shrinking the map (fewer debug meshes, not less real routing data) made the crash disappear.

**Test to confirm before trusting the 252×252 ceiling as a hard limit:**
1. Disable navigation debug drawing (`NavigationServer2D.set_debug_enabled(false)` at startup, or the equivalent editor Debug menu toggle) and reload the 600×400 map.
2. If it loads cleanly, the real ceiling isn't map size — it's debug-draw overhead, and 600×400 (or larger) is fine in an exported/release build where that debug drawing doesn't run.
3. If it still crashes with debug draw off, the RID pressure is coming from something else (possibly still the sheer count of baked nav polygons themselves, e.g. Godot's internal navmesh region bookkeeping) and 252×252 (or close to it) is a real near-term ceiling worth designing around.

**Correction to `scaling_architecture_notes.md` / `general_feedback.md`:** both docs state that without a registered `NavigationRegion2D`, `NavigationAgent2D` "degrades to straight-line movement." Reading `Unit.gd:134-140` shows that's not what happens:
```gdscript
func move_along_path():
    if !navigation_agent.is_navigation_finished():
        var next_path_position = navigation_agent.get_next_path_position()
        ...
```
All move-command movement is gated on `is_navigation_finished()` being false. With zero navmesh registered, there is nothing to path across, so this condition is true from the start and **the unit never moves at all** — not a straight line, nothing. That's consistent with what was observed before adding the navmesh ("they didn't move anywhere as they need NavigationAgent2D to do anything"). In other words, adding the navmesh wasn't jumping ahead of the plan — it was a prerequisite for the move-command path to do anything, full stop. Worth a one-line correction in those two docs next time either is touched.

**Severity:** Blocking for any map near this size until confirmed; likely a non-issue in an exported build if the cause is debug-draw only.

---

## 2. Attack-move commands silently abandoned early (~40/200 completed)

**Symptom:** Selecting all 200 units and issuing an attack-move, only about 40 actually traveled to/engaged at the destination — the other ~160 moved a short distance and then just stopped, with no errors.

**Root cause:** `Unit._check_for_colliders_reaching_target()` (`Unit.gd:149-160`), called every physics tick from `move_along_path()`:
```gdscript
func _check_for_colliders_reaching_target():
    if stop_timer.is_stopped():
        for i in get_slide_collision_count():
            var collider = get_slide_collision(i).get_collider()
            for unit in movement_group:
                if unit.get_ref():
                    if unit.get_ref() == collider:
                        if collider._has_reached_target():
                            stop_timer.start()
```
`movement_group` is the entire squad sharing this move order (`Player.get_movement_group()` → `weakref_selected`, up to all 200 selected units, assigned per-unit in `set_movement_target()`, `Unit.gd:173`). This function starts **this unit's own** `stop_timer` — a plain 1-second `Timer` (`Unit.tscn:43`) wired to `UnitStateMachine._on_StopTimer_timeout()` (`UnitStateMachine.gd:190-195`), which force-completes the command:
```gdscript
func _on_StopTimer_timeout():
    if state != State.DYING:
        _set_state(State.IDLE)
        parent.movement_target = parent.position
        active_command_type = Commands.NONE
```
— whenever a physical slide-collision happens against *any* squad-mate that has *already* reached *its own* destination. This is a "close enough, stop trying" heuristic that makes sense for a couple of units converging on one point, but at 200-unit density it becomes a chain reaction: front-rank units arrive first, rear-rank units — still far from their own destination — physically collide with those already-stopped front units (because they're marching as one tightly-packed block) and get contagion-triggered into giving up a second later, regardless of how far they actually are from their own target. This matches the observed pattern exactly: a leading slice completes the order, everyone behind it stalls early.

**Why it never showed up before:** at the previous test map's unit counts (11), it's rare for a trailing unit to physically collide with an already-arrived squad-mate mid-march. At 200 units moving as one block, it's close to guaranteed. Pre-existing logic, newly reachable at this density — not something the navmesh or population increase broke.

**Fix outline (targeted, minimal):** add a self-distance guard so the contagion only fires when *this* unit is also already reasonably close to its own target — i.e. it's genuinely wedged against an arrived squad-mate near the destination, not stopped early just because the front of the formation got there first:
```gdscript
if collider._has_reached_target():
    if position.distance_to(movement_target) < target_max * SOME_MULTIPLIER:
        stop_timer.start()
```
Pick `SOME_MULTIPLIER` (e.g. 3-5×) empirically — large enough to still unblock a unit that's genuinely stuck in a crowd at the destination, small enough that a rear-rank unit still marching across most of the map doesn't qualify.

**Fix outline (more thorough, for the later optimization pass, not now):** replace "did I bump into someone who arrived" with a direct stuck-detection signal on the unit itself — e.g. track ticks-since-meaningful-progress via `movement_command_timer`/`previous_distance_to_target` (already partially wired for a similar purpose in `_check_for_movement_progress()`, `Unit.gd:142-147`) and trigger the same stop behavior when *this* unit's own progress has stalled, independent of any squad-mate's state. More robust, bigger change — not needed to get a correct result now.

**Test to verify the fix:** re-issue an attack-move to the full 200-unit group on the 252×252 map and confirm all (or nearly all) units either reach the destination or are actively engaging, not idled early partway there.

**Severity:** High — this is a direct correctness bug affecting the core "does my army do what I told it to" loop at exactly the scale this map exists to test.

---

## 3. Box-selecting 200 units leaves some unselected

**Symptom:** Box-selecting the full 200-unit group didn't select all of them.

**Root cause:** `Player._query_units_in_rectangle()` (`Player.gd:158-179`) resolves box-selection via a physics shape query:
```gdscript
func _query_units_in_rectangle(rectangle_end, rectangle_start) -> Array[NodePath]:
    selection_rectangle.extents = abs(rectangle_end - rectangle_start) / 2
    var space = get_world_2d().direct_space_state
    var query = PhysicsShapeQueryParameters2D.new()
    query.set_shape(selection_rectangle)
    query.transform = Transform2D(0, (rectangle_end + rectangle_start) / 2)
    query.collide_with_bodies = false
    query.collide_with_areas = true
    var selected_areas := space.intersect_shape(query, 255)
    var paths: Array[NodePath] = []
    for area in selected_areas:
        if area.collider.name == "MouseDetection":
            if area.collider.get_parent().valid_commanders.has(player_id):
                paths.append(area.collider.get_parent().get_path())
    return paths
```
This already raises `intersect_shape`'s `max_results` from Godot's default of 32 up to 255 — so the classic "default cap" gotcha was already anticipated. The problem is what's competing for those 255 slots: `query.collide_with_areas = true` with **no `collision_mask` set**, so it matches *every* `Area2D` on every layer, not just `MouseDetection`. Every `Unit` has a second `Area2D` — `VisionRange` — and neither it nor `MouseDetection` has any `collision_layer`/`collision_mask` override in `Unit.tscn` (confirmed — both sit on Godot's default layer/mask). `VisionRange`'s `CircleShape2D` has a **100px radius** (e.g. `lizardkin/Lizardkin.tscn:347-348`), i.e. a 200px-wide detection circle, far larger than the small `MouseDetection` box. Any unit — friendly or enemy — whose vision circle merely overlaps the selection rectangle also returns a hit, only to be filtered out afterward by the `area.collider.name == "MouseDetection"` check on line 175.

So a 200-unit box-select is really competing for 255 slots against roughly 200 `MouseDetection` hits **plus** up to 200+ `VisionRange` hits from the same units (plus any other nearby units' vision circles that reach into the box). `intersect_shape()` gives no ordering guarantee, so once the buffer overflows, an unpredictable subset of the wanted `MouseDetection` hits gets silently dropped — those units' `NodePath`s never make it into `paths`, never get RPC'd to `_execute_box_selection`, and `select()` is never called on them. That's the exact symptom: a seemingly-random fraction of the box left unselected, worse at higher counts.

**Fix outline:** give `MouseDetection` its own dedicated `collision_layer` (e.g. layer 2) in `Unit.tscn` — removing it from the default layer it currently shares with `VisionRange` — and set `query.collision_mask` in `_query_units_in_rectangle()` to that layer only. This removes `VisionRange` (and anything else) from the competition entirely, rather than just buying more headroom by raising `255` further (which would still eventually break at a high enough density, and wastes query cost on irrelevant hits regardless). Only one call site in the whole codebase reads `MouseDetection` (`Player.gd:175`), so this is a contained, low-risk change — no other system depends on it sharing a layer with anything else.

**Test to verify the fix:** box-select the full 200-unit group and confirm the selection-ring sprite (`Unit.select()`'s `$Selected.visible = true`) lights up on all 200, not a subset.

**Note — this is independent of Finding 2:** both show up as "some of my 200 units didn't do what I asked," but they're unrelated bugs on unrelated code paths (a selection query vs. a movement state-machine timer). Worth isolating with a quick sanity check: box-select 200 units and count how many show the selection ring *before* issuing any move/attack order. If the selection itself is already short, that's this bug, not Finding 2.

**Severity:** High — same category as Finding 2, blocks reliably commanding the full group this map exists to test.

---

## 4. Health bars render unconditionally (free optimization)

**What:** `HealthComponent`'s `ProgressBar` (`kobolds_rts/src/components/HealthComponent.gd`) has no visibility gating — it draws every frame for every unit regardless of selection or damage state. `Unit.select()`/`deselect()` (`Unit.gd:111-124`) already has the exact pattern to copy for the selection ring (`$Selected.visible = true/false`).

**Fix outline:** default the health bar's `visible` to `false`; set it `true` when the unit is selected and/or when `health_component.value < max_value` (i.e. damaged), mirroring the existing `select()`/`deselect()` toggle. Hook the damage-triggered visibility into wherever `receive_damage()` runs (`HealthComponent.gd:10-11`).

**Effort:** Trivial — a few lines, one existing pattern to copy, no new architecture.

---

## 5. `closest_enemy()` re-sorts from scratch every physics tick

**What:** `Unit.closest_enemy()` (`Unit.gd:213-216`) calls `possible_targets.sort_custom()` with no caching, invoked from `UnitStateMachine._get_transition()` every physics tick for every unit in most states — including idle. `closest_enemy_within_range()` calls it up to 3× per invocation.

**Fix outline:** cache the sorted result; only re-sort inside `_on_VisionRange_body_entered`/`_on_VisionRange_body_exited` (`Unit.gd:191-198`), which already fire only on real membership change. `closest_enemy()` becomes a cheap read of the cached value.

**Effort:** Small — entirely inside `Unit.gd`, no new files. Confirmed still present exactly as `scaling_architecture_notes.md` Hurdle 2 described it.

---

## 6. `movement_group` is a linear-scan `Array`

**What:** `Player.get_movement_group()` (`Player.gd:135-136`) returns `weakref_selected` as a plain `Array` (up to ~200 entries for a full-group move). `Unit._check_for_colliders_reaching_target()` (`Unit.gd:149-160` — the same function at the center of Finding 2) does `for unit in movement_group` as an O(n) membership check, every physics tick, for every moving unit.

**Fix outline:** represent `movement_group` as a `Dictionary` keyed by instance (assigned in `set_movement_target()`, `Unit.gd:165-175`), so the membership check becomes `movement_group.has(collider)` (O(1)).

**Effort:** Small — a data-structure change in two existing functions, no new logic. Since this touches the exact same loop as Finding 2's fix, do them together (see below) rather than as two separate passes over the same code.

---

## Suggested Order of Operations

1. **Fix box-selection (Finding 3) first** — fully independent of everything else here, low risk, and immediately testable (select 200, count highlighted units).
2. **Fix the attack-move stop_timer contagion (Finding 2)** — independent of Finding 3, testable by re-issuing an attack-move to the full 200-unit group.
3. **While already inside `_check_for_colliders_reaching_target()` for Finding 2, do the `movement_group` Array→Dictionary change (Finding 6) in the same pass** — same function, same loop, no reason to touch it twice.
4. **Do the `closest_enemy()` caching (Finding 5) as its own small pass** — different function, but same file; fine to bundle with step 3 or do separately.
5. **Do the health bar visibility fix (Finding 4) any time** — fully isolated, zero interaction with anything else here.
6. **Re-test** the full 200v200 attack-move scenario on the 252×252 map after steps 2-3, before drawing conclusions about remaining lag — some of what read as "laggy combat" in the original playtest may partly have been units stuck mid-command from Finding 2, not pure CPU cost.
7. **Separately, run the debug-nav-draw experiment from Finding 1** at 600×400 — unrelated to all of the above, can happen any time.
8. Once the above is settled, proceed to `stress_test_map.md`'s remaining Definition of Done item: a full profiler-instrumented 200v200 match, to see what (if anything) from `scaling_architecture_notes.md`'s remaining hurdles (1, 6, 7, 8) actually needs attention next.
