# Optimization + Polish Pass (2026-09-20)

**Status:** Consolidated update, written after re-reading `scaling_architecture_notes.md`, `first_playtest_findings.md`, and `fog_of_war_minimap_optimization.md` against the *current* code (not just the prior docs) — a lot has shipped since 2026-08-02 and the old docs no longer agree with what's actually in the repo. This doc corrects the record on what's done, re-ranks what's still open, and reframes priority around the new stated goal: an itch.io demo in the next few months, with optimization work as both real prep and something fun to dig into.
**Phase:** Late Phase 6 / early Phase 7 territory — the tilemap layer and a real map built on it are new since the last stress-test pass, along with the Lizardkin Scout.
**Relates to:** `notes/2026-07-08_large-scale-stress-test/*` (the docs this one reconciles), `notes/2026-09-15_tilemap-bugs/tilemap_layer_bugs.md` (its three findings — see below, all now fixed), `known_bugs_and_debt` / `roadmap` memory (several corrections below should be folded back into those).

---

## Part 1 — Already fixed since the last pass (don't re-propose these)

Checked directly against the current code today. The developer has quietly closed out more of the old stress-test backlog than the notes/memory currently give credit for:

1. **Save/load position-key collision (`scaling_architecture_notes.md` Hurdle 8, the long-standing `known_bugs_and_debt` item) — FIXED.** `SaveLoadManager.save_units()` now builds an `index_by_instance_id` map and keys `attack_target_index`/`possible_target_indices` off save-order index, not `unit.position`. The two-units-at-the-same-pixel collision this doc worried about can't happen anymore.
2. **`team_data` shallow-duplicate bug (`small_confirmed_bugs.md` Bug 4) — FIXED.** `save_game_manager_data()` now does `team_data.duplicate(true)`, so each team's `score_data` is its own object.
3. **Box-selection dropping units at high density (`first_playtest_findings.md` Finding 3) — FIXED.** `MouseDetection` has its own collision layer now (layer 4, bit value 8) and `_query_units_in_rectangle()` sets `query.collision_mask = 8`, so `VisionRange` no longer competes for the 255-result buffer.
4. **`UnitStateMachine.gd`'s MOVING state — the missing `elif` (`known_bugs_and_debt` memory) — FIXED.** The enemy-spotted check and the destination-reached check are now one `if`/`elif` chain (`UnitStateMachine.gd:121-124`), so a unit that both spots an enemy and reaches its destination on the same tick no longer gets its `ENGAGING` transition silently overwritten.
5. **All three `notes/2026-09-15_tilemap-bugs/tilemap_layer_bugs.md` findings — FIXED.** `ExpeditionBridgeTileMap.tscn`'s `TerrainLayer` now has a `TileSet` assigned (both sub-resources present), `Minimap.gd`'s `_sample_terrain_color()` has the `tile_set == null` guard, `AnimationController.gd` now has its own `_physics_process()` recomputing facing every tick from `get_next_path_position()`, and `Player._on_minimap_left_clicked()` calls `camera.reset_smoothing()`.

**Action item:** update `known_bugs_and_debt.md` and `roadmap.md` memory to drop items 1, 2, and 4 above (they're currently listed as open/fixed-with-caveats) and mark the tilemap-bugs doc as fully closed. I'll do this at the end of this session unless you'd rather I leave the memory alone.

---

## Part 2 — Still open, re-ranked for "demo in a few months"

Everything below was re-confirmed against the current code today (line numbers are current, not carried over from the old docs). The old docs ranked these purely by CPU cost at 200v200. That's still useful, but it's not the only lens now — a demo means real people (not just you stress-testing) will notice a unit army half-ignoring an order, or a laggy fog-of-war, way before they'd ever notice `movement_group` being an `Array` instead of a `Dictionary`. Re-ranked accordingly:

### Tier 1 — Correctness bugs that will embarrass a demo, fix first

**1. Attack-move contagion — large group moves still silently abandon early.**
`Unit._check_for_colliders_reaching_target()` (`Unit.gd:153-164`) is unchanged from `first_playtest_findings.md` Finding 2 — still no self-distance guard. At 200 units this was ~160/200 abandoning early; even at a demo-scale skirmish (say, 15-30 units per side), any tight formation still risks the same "front rank arrives, rear rank collides and gives up early" chain reaction. This is the single most visible "my game feels broken" bug in the whole list, because it's directly in the "give an order, watch it work" loop every player will exercise in the first 30 seconds.
- **Fix (already fully speced, unchanged):** in `_check_for_colliders_reaching_target()`, guard the contagion with this unit's own distance to its target before starting `stop_timer`:
  ```gdscript
  if collider._has_reached_target():
      if position.distance_to(movement_target) < target_max * 4.0:
          stop_timer.start()
  ```
  Pick the multiplier empirically (3-5× `target_max` was the original suggestion) — large enough that a unit genuinely wedged in a crowd at the destination still unblocks, small enough that a unit still marching across the map doesn't.
- **Where:** `Unit.gd:153-164`.
- **Test:** issue an attack-move to a full formation (doesn't need to be 200 — even 20-30 units in a block should reproduce it) and confirm all of them either arrive or engage, not just the front ranks.

### Tier 2 — Small, contained, and genuinely fun (all still exactly as speced in the old docs, none of the code below has changed)

These are the "optimization work as a fun side activity" items — each is a single function, in one file, with a known pattern to copy. Good candidates to knock out in an evening each.

**2. `closest_enemy()` unthrottled re-sort every physics tick.** `Unit.gd:222-232`, unchanged. Cache the sorted result, invalidate on `_on_VisionRange_body_entered`/`_exited` (`Unit.gd:195-207`, already fire only on real change). Full fix in `scaling_architecture_notes.md` Hurdle 2 / `fog_of_war_minimap_optimization.md` Hurdle 5 — the `_cached_closest_enemy` + `_refresh_closest_enemy()` sketch there is still accurate, copy it as-is.

**3. `movement_group` is still a linear-scan `Array`.** `Unit.gd:19,160`, `Player.gd:144` (`get_movement_group()`), unchanged. Since you're already going to be inside `_check_for_colliders_reaching_target()` for Tier 1's fix, do the `Array` → `Dictionary`-keyed-by-instance change in the same pass — same function, same loop, no reason to open it twice. Full fix in `scaling_architecture_notes.md` Hurdle 3 / `first_playtest_findings.md` Finding 6.

**4. Health bars still render unconditionally.** `HealthComponent.gd` is still exactly the 11-line file `fog_of_war_minimap_optimization.md` Hurdle 7 quoted — no visibility gating at all. `Unit.select()`/`deselect()` (`Unit.gd`) already has the `$Selected.visible = true/false` pattern to copy; hide the bar by default, show it on select and/or while damaged. **Worth noting:** this is also groundwork for the roadmap's still-open Phase 6 item "black-background, player-color-bordered health bars" — if you're touching `HealthComponent.gd`/`HealthComponent.tscn` for the visual redesign anyway, do the visibility gating in the same pass rather than two separate trips through the same scene.

**5. Fog of War rebuilds its entire texture from scratch every 0.2s.** `FogOfWar._rebuild_fog_texture()` (`src/player/FogOfWar.gd:77-95`) is completely unchanged from `fog_of_war_minimap_optimization.md` Hurdle 1 — still a fresh `Image` + full `grid_size.x * grid_size.y` loop of `set_pixel()` calls every tick, regardless of whether anything actually changed. On any map with real size to it (not just `StressTestMap`), this is a fixed tax that scales with map area, not unit count or camera view — meaning it's just as real a cost on a modest demo map as on the stress-test map, just smaller in absolute terms. The full incremental-update rewrite (persistent `fog_image`, only touch cells that crossed a visibility boundary since last tick, skip the GPU upload entirely on a quiet tick) is already fully written out in that doc — copy it as-is, it's still accurate against the current code.

**6. Fog of War scans every unit in the game twice per tick.** Same file, `_get_local_team_units()` + the re-query inside `_update_enemy_unit_visibility()` (`FogOfWar.gd:40-51`), unchanged. Fold into the same pass as #5 — the one-pass partition sketch in that doc (`team_units` / `enemy_units` built together, `_update_enemy_unit_visibility()` taking `enemy_units` as a parameter) still applies verbatim.

**7. Minimap re-resolves each unit's blip color from its shader material every redraw.** `ui/Minimap.gd:65-68`, unchanged — `PlayerColorRegistry.get_option(...)` + `get_shader_parameter("base_color")` is still redone per unit, per redraw (~6.7Hz), even though a player's color is fixed for the whole match. `fog_of_war_minimap_optimization.md` Hurdle 3's `_blip_color_cache` keyed by color string is a 10-line addition, unchanged and still accurate.

**8. Fog/Minimap update timers are still at their original, never-tuned intervals.** `Player.tscn:34` (`UpdateTimer.wait_time = 0.2`) and `ui/CommandCardUI.tscn:54` (`RedrawTimer.wait_time = 0.15`) are both untouched. This is still the cheapest possible experiment in this whole list — bump both to `0.3`-`0.4` and see if it's visually indistinguishable. Do this *after* #5-#7 land, not instead of them, so you're not compensating for the O(n²)-ish full-rebuild cost by just running it less often.

### Tier 3 — Deliberately still deferred (don't reach for these yet)

Nothing here has changed status from the old docs, but worth restating plainly given the "demo in a few months" framing, so it's clear these aren't secretly on the critical path:

- **Per-unit node/physics overhead + offscreen culling / "activity tiering" LOD** (`scaling_architecture_notes.md` Hurdle 1, the `UnitActivityManager` autoload idea). Genuinely fun, genuinely a real subsystem, but it's sized for 200v200-scale battles. A demo aimed at "first impressions" and modest skirmish/scenario sizes almost certainly doesn't need it — re-run `StressTestMap` with the Tier 2 fixes in and the profiler open before deciding this is actually worth building. If it turns out fun-for-its-own-sake is the real motivation (which is a completely legitimate reason to build something), that's a fine call to make explicitly — just don't back into it thinking the demo requires it.
- **`NavigationAgent2D` RVO avoidance replacing the raycast steering system** (Hurdle 6). Confirmed real navmesh pathfinding has been active this whole time (not a gap — see the 2026-07-25 correction in `known_bugs_and_debt` memory), so this is purely about avoidance quality, not "does pathfinding work at all." Strictly better end state, genuinely a rewrite to get there (imperative raycast steering → `velocity_computed` callback, real RVO parameter tuning, untested interaction with `Utility.flock_movement()`'s formation offsets). Not demo-blocking.
- **Multiplayer RPC batching / unbatched per-event combat RPCs** (Hurdle 7). Explicitly Phase 8 scope per the roadmap (`known_bugs_and_debt`/`roadmap` memory — "rework multiplayer architecture to be more robust" is its own later phase, deliberately not pulled forward). A single-player-first itch.io demo doesn't need this.
- **`possible_targets` cap** (Hurdle 8's secondary suggestion, capping vision-range target lists to the N nearest). Only matters at the density that made the closest-enemy sort expensive in the first place; the caching fix in Tier 2 #2 addresses the actual observed cost without needing this too. Revisit only if profiling after #2 still shows target-list size as a factor.

---

## Suggested order of operations

1. **Tier 1's attack-move contagion fix, alone first.** It's a correctness bug, it's small, and it's independently testable (issue a formation move, watch it complete).
2. **While already inside `_check_for_colliders_reaching_target()`, do the `movement_group` Array→Dictionary change (Tier 2 #3) in the same pass** — same function, same loop.
3. **`closest_enemy()` caching (Tier 2 #2)** — different function, same file (`Unit.gd`), fine to bundle with step 2 or do as its own quick pass.
4. **Fog of War incremental update + merged unit scan (Tier 2 #5 + #6)** — same file, same functions, do together.
5. **Minimap blip color cache (Tier 2 #7)** — fully independent, small, any time.
6. **Health bar visibility (Tier 2 #4)** — fully independent; consider timing this to land alongside the roadmap's health-bar visual redesign rather than as two separate touches of the same scene.
7. **Timer interval experiment (Tier 2 #8)** — do last, after the real fixes are in, so it's measuring real improvement rather than masking remaining cost.
8. **Re-run `StressTestMap` with the profiler open (Debugger → Profiler/Monitors)** after 1-7 land. This is the actual decision point for whether Tier 3's bigger architecture is worth pursuing at all before the demo, or purely a "build it because it's interesting" project for later.

Steps 1-3 touch `Unit.gd`/`Player.gd`; steps 4-5 touch `FogOfWar.gd`/`Minimap.gd`. Two natural, independently-testable sessions if you want to split this across more than one sitting.

---

## Why this re-ranking, not just the old severity order

The 2026-07-08/08-02 docs ranked everything by "what will hurt most at 200v200," because that's what the stress-test map was built to answer. That's still a valid question and steps 4-8 above still serve it. But "playable demo on itch.io in a few months" is a different goal than "does this survive a 400-unit battle" — it cares more about *a stranger's first five minutes* than about a scale you may not even ship in the demo itself. That's why the attack-move contagion bug — a correctness bug that was always going to be Tier-1-serious at *any* scale a real player might actually try — gets pulled ahead of everything that's "only" a performance cost, even the high-severity ones.
