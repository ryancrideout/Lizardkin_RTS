# North Star: Architecture for Large-Scale Battles (200v200)

**Status:** Exploratory — food for thought, not a committed implementation plan. Written 2026-07-08 ahead of building `stress_test_map.md`, as a map of what to look at once real numbers come back.
**Phase:** Phase 5 context, but most of what's here is genuinely undated — build it if and when the stress test proves it's needed, not before.
**Relates to:** `stress_test_map.md` (the map that will actually validate or invalidate everything below), `notes/notes_multiplayer.md` (Issues 1, 4, 5 — several hurdles here connect directly to already-tracked multiplayer work), `known_bugs_and_debt` memory (the position-keyed save/load bug, elevated in priority by this doc)

---

## How to Use This Document

This is a ranked list of hunches, each grounded in reading the actual code — not a to-do list. The right sequence is: build `stress_test_map.md` with the architecture completely unchanged, run a real 200v200 match with Godot's built-in profiler open (Debugger → Profiler and Monitors tabs — both are free, built into the editor, and will show frame time, physics object counts, and draw calls in real time), and only then come back here and match what you actually observed against the ranked list below. Most of these are small, surgical, localized fixes — there's little cost to deferring all of them until the stress test proves which ones are real, and every one below already cites exactly where the fix would go so this doc stays useful whenever you get there, not just today.

---

## Ranked Hurdles

### 1. Per-unit node/physics overhead, with zero pooling or offscreen culling — likely the first wall

**Current behavior:** every unit instance carries ~23 scene-tree nodes, including a `CharacterBody2D`, 2 `Area2D`s (`MouseDetection`, `VisionRange`), and 5 `RayCast2D`s used for obstacle steering (`Lizardkin.tscn`, `Deathknight.tscn`, `Unit.tscn` — all confirmed at 23 nodes each). At 400 units that's roughly **9,200 scene-tree nodes** and **~1,200 physics collision objects**, all created eagerly (maps place units as static baked scene children, and `SaveLoadManager.load_game()` instantiates them fresh from save data too — no pooling exists anywhere in the codebase, confirmed by a repo-wide search for `pool|lazy`). There is also **zero use of `VisibleOnScreenNotifier2D`/`VisibleOnScreenEnabler2D`** anywhere — units off-screen (which will be most of them, most of the time, on a map big enough to hold 400 units and a camera that only shows a fraction of it) still run their full per-frame processing stack regardless of visibility.

**Why it's a hurdle at 200v200:** this is CPU/physics-server load, not something that needs combat or networking to trigger — it exists the instant 400 units are on the map and idle. It's also the one hurdle here that's purely about raw quantity rather than a specific inefficient algorithm, which makes it the most likely thing to show up as a flat frame-rate floor regardless of what else is optimized.

**Proposed direction:** the biggest lever isn't pooling (this map spawns once per match, not continuously, so pooling's usual benefit — avoiding repeated instantiate/free churn — doesn't really apply here) — it's **reducing per-unit node count and adding distance/activity-based tiering**. Two concrete angles:
- If the raycast-based steering system (5 `RayCast2D`s per unit) gets replaced by Godot's built-in `NavigationAgent2D` avoidance (see Hurdle 6) that alone removes 5 physics nodes and up to ~2,000 raycast queries/frame at full movement.
- A lightweight "activity tiering" system: periodically (not every frame — e.g. once every 10-30 frames) check each unit's distance from the active camera / involvement in combat, and call `set_physics_process(false)` / `set_process(false)` on units that are both off-screen and not currently in combat, re-enabling when either condition changes. This is new architecture, not a patch to an existing function.

**Where it lives:** the raycast removal is a change to existing `Unit.gd` (`_move_with_avoidance()`, `_obstacle_ahead()`, `_get_viable_ray()`) contingent on Hurdle 6's decision. The activity-tiering idea is genuinely new — it doesn't fit naturally inside `Unit.gd` itself (a unit shouldn't need to know about camera state), so it would want its own small autoload, something like `src/globals/UnitActivityManager.gd`, that owns a periodic timer and iterates registered units. This is the one item in this doc that's a real new subsystem rather than a fix to something existing — treat it as the "if you actually need it" option, not a given.

**Severity:** High — likely the first thing that shows up as a flat frame-rate cost, independent of what units are doing.

---

### 2. Combat target acquisition — unthrottled full re-sort every physics tick

**Current behavior:** `Unit.closest_enemy()` calls `possible_targets.sort_custom()` from scratch, with no caching, no throttling, and no early-out:

```gdscript
func closest_enemy():
	if possible_targets.size() > 0:
		possible_targets.sort_custom(_is_a_closer_than_b)
		return possible_targets[0]
	else:
		return null
```
(`Unit.gd:211-216`) — and `closest_enemy_within_range()` calls `closest_enemy()` up to **three times per invocation** (`Unit.gd:218-225`), meaning up to three full re-sorts per call site. This is invoked from `UnitStateMachine._get_transition()`, which runs **every physics tick, for every unit, in every state** (`UnitStateMachine.gd:32-35`) — including the default idle branch every unit sits in after finishing a command:

```gdscript
State.IDLE:
	match active_command_type:
		Commands.NONE:
			if parent.closest_enemy() != null:
				...
```
(`UnitStateMachine.gd:115-118`)

`possible_targets` itself is maintained efficiently — it's populated only by `VisionRange` `Area2D` enter/exit signals (`Unit.gd:189-196`), not a per-frame scan of the whole map — so the list being sorted is small and cheap to *build*. The expense is re-*sorting* it from scratch every tick even when nothing in it has changed.

**Why it's a hurdle at 200v200:** in dense melee (exactly what a 200v200 clash produces), many units will have several enemies simultaneously inside their 100px vision radius. Every one of those units re-sorts its list, up to 3x per call site, every single physics tick (60/sec), whether or not the list actually changed since the previous tick. This is the one hurdle in this doc most directly tied to *combat density* rather than raw unit count, which is why it's ranked as the single most likely CPU hotspot once the two armies actually engage rather than just stand near each other.

**Proposed direction:** cache the sorted result and only re-sort when `possible_targets` actually changes — i.e., move the sort into `_on_VisionRange_body_entered`/`_on_VisionRange_body_exited` (which already fire only on real change) instead of on every read. `closest_enemy()` becomes a cheap return of a cached value; the redundant 3x-per-call-site issue in `closest_enemy_within_range()` disappears for free once there's nothing expensive left to call three times.

**Where it lives:** entirely inside the existing `Unit.gd` — no new files, no new subsystem. This is the cheapest, most surgical fix in this entire document relative to its likely impact.

**Severity:** High — most likely bottleneck once combat actually starts, and the fix is small.

---

### 3. `_check_for_colliders_reaching_target()` — a linear-array-membership check scaling with squad size

**Current behavior:**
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
(`Unit.gd:147-158`) — `movement_group` is the entire selected squad for the active move order (up to ~200 entries for a 200-unit move command), and this runs every physics tick for every currently-moving unit.

**Why it's a hurdle at 200v200:** the inner `for unit in movement_group` is a linear array scan used purely to answer a membership question ("is this collider one of my squad-mates?"). With squads up to 200 units and this running every tick per moving unit, the *pattern* here — array scan instead of a hashed lookup — is the exact kind of inefficiency that's invisible at 5 units and real at 200.

**Proposed direction:** the fix is a data-structure change, not new logic: represent `movement_group` as a `Dictionary` keyed by instance (or instance ID) instead of an `Array`, so the membership check becomes `movement_group.has(collider)` (O(1)) instead of a linear scan (O(n)).

**Where it lives:** `Player.get_movement_group()` (wherever `movement_group` is currently assembled and handed to units via `set_movement_target()`, `Unit.gd:171`) and this loop in `Unit.gd`. No new files.

**Severity:** Medium-high, specifically during large group moves (which a 200v200 stress test will do constantly).

---

### 4. Health bars render unconditionally — cheap, free-standing fix

**Current behavior:** `HealthComponent`'s `ProgressBar` has no visibility gating at all (`HealthComponent.tscn`, `HealthComponent.gd`) — it draws every frame for every unit regardless of selection, damage, or on-screen state. Contrast with the unit's selection ring, which is already correctly gated:
```gdscript
func select():
	selected = true
	$Selected.visible = true
	...
func deselect():
	selected = false
	$Selected.visible = false
	...
```
(`Unit.gd:109-122`)

**Why it's a hurdle at 200v200:** minor per-unit draw-call/paint cost, ×400 — not a major bottleneck on its own, but genuinely free to fix and there's an existing, working pattern in the same file to copy.

**Proposed direction:** hide the health bar by default, show it when selected and/or when `health_component.value < max` (i.e., damaged) — mirroring `select()`/`deselect()`'s existing `visible` toggle exactly.

**Where it lives:** `HealthComponent.gd` + wherever damage is applied (`receive_damage`), plus hooking into `Unit.select()`/`deselect()`. No new files.

**Severity:** Low impact, but do this regardless of what the stress test shows — it's essentially free.

---

### 5. No offscreen culling anywhere

Covered as part of Hurdle 1's proposed direction (the "activity tiering" idea) — called out again here on its own because it's worth understanding as a distinct concept from raw node count: even if node count/physics load turns out fine, a unit standing idle on the far side of a map big enough to hold 400 units is still running its full per-frame stack (state machine transition checks, vision-based target scanning, animation) for zero player-visible benefit. This is the kind of thing that matters *more*, not less, as the map (built in `stress_test_map.md`) gets bigger — small maps don't have this problem because everything's roughly on-screen already.

**Severity:** Medium — compounds Hurdle 1, and becomes more relevant the larger the map is, independent of unit count.

---

### 6. Navigation/avoidance — not a problem today, but a decision point if it becomes one

**Current behavior:** every unit has a real `NavigationAgent2D` (`Unit.gd:42`), and movement code calls into it (`set_movement_target()`, `move_along_path()` at `Unit.gd:132-138`) — but **neither `SingleplayerTestMap.tscn` nor `BaseMap.tscn` contains a `NavigationRegion2D`** (confirmed via a repo-wide search — zero matches). With no navmesh registered, `NavigationAgent2D.get_next_path_position()` degrades to a straight line toward the target. The only *actual* obstacle avoidance live today is `_move_with_avoidance()`'s 5-raycast steering system (`Unit.gd:178-184`), and it only reacts to what's immediately in front of a unit — there's also a known, pre-existing bug where units only register as obstacles while idle/attacking, not while moving (`UnitStateMachine.gd:167`'s own comment: *"This current implementation causes moving units to circle around idle ones."*), meaning there's no real separation behavior between two simultaneously-moving units at all — whatever anti-clumping happens comes entirely from `CharacterBody2D`'s physics-engine collision response in `move_and_slide()`.

**Why this matters for `stress_test_map.md` specifically:** the instinct that "Godot's A* will be too expensive for 400 units" doesn't apply yet, because pathfinding isn't actually being exercised on any real map today. It *would* become relevant the moment a `NavigationRegion2D` gets added — at that point, every moving unit (up to 400) queries `NavigationServer2D` every physics tick it's moving, which is a real, currently-untested concurrency cost. This is exactly why `stress_test_map.md` deliberately does **not** add a navmesh to the new map in the same pass as the population increase — so this specific question stays isolated and testable on its own later, rather than confounded with "does 400 units work at all."

**Proposed direction, if/when you do want real navmesh routing:** Godot's `NavigationAgent2D` has built-in RVO-based avoidance (`avoidance_enabled = true` + a `velocity_computed` signal callback) specifically designed for "many agents avoiding each other" — this is very likely a better direction than extending the current custom raycast system, since it would simultaneously fix the known "moving units circle idle ones" bug *and* hand the avoidance computation to a system Godot has already optimized for this exact scenario, rather than rolling more custom steering logic. This is speculative and shouldn't be pursued until there's an actual map/scenario that needs real obstacle-aware routing (a campaign mission with real terrain chokepoints, for instance) — not needed for the current open-field stress test.

**Where it lives:** a `NavigationRegion2D` + baked `NavigationPolygon` per map that wants it, plus a rewrite of `Unit.gd`'s `_move_with_avoidance()`/`move_along_path()` to use the agent's avoidance callback instead of manual raycasts.

**Severity:** Not a current problem. Flag as "the next thing to benchmark" the moment any map introduces a real navmesh.

**Correction added 2026-08-02 — this is a strict upgrade in end state, not in the effort/risk needed to get there; don't treat it as a free removal of dead weight.** Discussed with the developer while weighing further optimization options beyond the fog-of-war/minimap pass. The destination genuinely looks strictly better — fewer nodes (removes 5 `RayCast2D`s/unit), and it plausibly fixes the known idle-vs-moving circling bug for free (RVO avoidance treats a stationary agent as just another agent with zero velocity, which other agents naturally route around, instead of needing the current hand-rolled collision-layer toggle). But getting there has three real costs, not just a parameter flip:
1. **Different control flow, not a toggle.** The raycast system steers imperatively every frame. `NavigationAgent2D`'s avoidance works via a `velocity_computed` signal callback — set a desired velocity, get back an RVO-adjusted `safe_velocity`, apply that to `move_and_slide()` instead. This is a real restructuring of `Unit.gd`'s movement code.
2. **RVO needs tuning, and bad tuning can look worse before it looks better.** `neighbor_distance`, `max_neighbors`, `time_horizon` set wrong can produce jittery, indecisive movement in tight formations or chokepoints — exactly the dense-block scenario this stress test exists to exercise. No guarantee it looks good at this density out of the box.
3. **Untested interaction with the existing formation system.** `Utility.flock_movement()` already gives each unit in a group-move its own explicit offset target. Layering RVO avoidance on top means two systems nudging a unit's path at once — plausibly fine, but genuinely unverified, not something to assume "just works" without testing.

**How to apply:** still a good direction, just budget it as a real rewrite-plus-tuning-pass, not a quick swap, when it's actually picked up.

---

### 7. Unbatched per-event combat RPCs + continuous per-unit position replication (multiplayer only)

**Current behavior:** box-select-and-command traffic is already efficient — `issue_units_command` is **one RPC per command**, with payload size growing linearly (not quadratically) with squad size via `Utility.flock_movement()`'s position-offset array (`Player.gd:60-70`, `299-323`). The real per-event cost is elsewhere: `receive_damage.rpc()` fires once per melee hit (`Unit.gd:278`), `set_dying_state.rpc()` and `GameManager.sync_score_bounty.rpc()` fire once per death (`Unit.gd:240,243`) — all unbatched, one independent reliable RPC per event. Separately, **every unit has its own `MultiplayerSynchronizer`** replicating position on-change (`Lizardkin.tscn:444-445`) — 400 independent continuous replication streams, additive to the command/combat RPC traffic.

**Why it's a hurdle at 200v200:** only relevant if the stress test is run in multiplayer mode. A dense simultaneous engagement between 400 units could generate dozens-plus individual damage/death RPCs per second network-wide, on top of 400 continuously-replicating position streams — a meaningfully different load profile than the 5v5-scale testing this RPC design has presumably seen so far.

**Proposed direction:** this connects directly to already-tracked work in `notes/notes_multiplayer.md` Issue 1, which independently recommends moving `receive_damage` from `"any_peer"` to `"authority"` (host-validated) for correctness reasons. That fix creates a natural insertion point for batching too — once the host is the single place damage gets confirmed, it's a small step further to accumulate a tick's worth of damage/death events and flush them in one message instead of one-RPC-per-event. Don't build this preemptively; it's only worth doing if a multiplayer stress-test run actually shows network-side stalling (as opposed to the CPU-bound hurdles above, which will show up in single-player too).

**Where it lives:** `Unit.gd`'s damage/death RPC call sites, plus wherever `notes/notes_multiplayer.md` Issue 1's authority fix ends up living (likely `HealthComponent.gd` and `GameManager.gd`) — build them together, not separately.

**Severity:** Medium, and scoped specifically to multiplayer testing — test single-player first per `stress_test_map.md`'s decision 6, so you know whether any slowdown you see is this or one of the CPU-bound hurdles above.

---

### 8. Save/load: position-as-key collisions and uncapped `possible_targets`, both more likely at this density

**Current behavior:** this is a previously-known, already-tracked bug (see `known_bugs_and_debt` memory) — `SaveLoadManager` uses `unit.position` (a `Vector2`) as the sole dictionary key to resolve attacker/target relationships on load (`SaveLoadManager.gd:114,124,131,134`). Any two units occupying the exact same float position at save time silently collide, with the second overwriting the first's entry. Separately, `possible_targets` (the vision-based enemy list from Hurdle 2) is uncapped — in a dense clash it can grow toward the size of the entire opposing army per unit.

**Why it's more of a hurdle at 200v200 specifically:** the loop structure in `load_game()` itself is not quadratic (`Dictionary` lookups are O(1) average, so the outer loops are O(n) — confirmed by reading the full function), but the *data* being iterated can effectively make the real-world cost approach O(n²) if `possible_targets` lists are large during a dense fight. More importantly, the position-collision bug's *likelihood*, not its cost, is what changes: `flock_movement()`'s tight formation packing, units converging on the same `attack_target` position, and sheer density all make exact position overlap meaningfully more probable at 400 units than at 11.

**Proposed direction:** this doc doesn't need to invent a fix — the existing tracked recommendation (a UUID or index-based unit identity instead of position-based keys) is the right one; this stress test just makes it a more urgent thing to actually verify, since it's likely to be the first realistic scenario to actually trigger the collision rather than a theoretical one. Separately, capping `possible_targets`'s size (e.g., only track the N nearest enemies rather than every enemy in vision range) would help both this hurdle and Hurdle 2's sort cost at the same time — worth doing as one change if either turns out to matter.

**Where it lives:** `SaveLoadManager.gd` + adding a `unit_id` field to `Unit.gd`, exactly as already scoped in the existing known-bugs note. The `possible_targets` cap, if pursued, lives in `Unit.gd`'s `_on_VisionRange_body_entered()`.

**Severity:** Medium — genuinely more likely to trigger at this density than a leftover theoretical concern, so treat a successful save/load round-trip on the stress-test map as a real test of this, not just a formality.

---

## Summary Table

| # | Hurdle | Type | Severity | Where it lives |
|---|---|---|---|---|
| 1 | Per-unit node/physics overhead, no pooling/culling | CPU (solo + multiplayer) | High | New: `UnitActivityManager` autoload; existing: `Unit.gd` raycast removal (contingent on #6) |
| 2 | Unthrottled `closest_enemy()` re-sort every tick | CPU (solo + multiplayer) | High | Existing `Unit.gd` — cache + invalidate on vision enter/exit |
| 3 | `movement_group` linear-scan membership check | CPU (solo + multiplayer) | Medium-high | Existing `Player.gd` / `Unit.gd` — Array → Dictionary |
| 4 | Health bars always rendering | CPU (solo + multiplayer) | Low, free to fix | Existing `HealthComponent.gd` |
| 5 | No offscreen culling | CPU (solo + multiplayer) | Medium, grows with map size | Same as #1 |
| 6 | Navigation/avoidance (currently inert) | CPU (future, if navmesh added) | N/A now — benchmark when introduced | New `NavigationRegion2D` per map; rewrite `Unit.gd` avoidance |
| 7 | Unbatched combat RPCs + per-unit replication | Networking (multiplayer only) | Medium | `Unit.gd` + `notes_multiplayer.md` Issue 1's authority fix |
| 8 | Save/load position-key collision + uncapped targets | Save/Load (solo + multiplayer) | Medium, more likely now | `SaveLoadManager.gd` + `Unit.gd` (`unit_id`) |

---

## Signals to Watch For During the Actual Stress Test

| What you observe | Most likely cause |
|---|---|
| Frame rate is low even with all units idle and no combat happening | Hurdle 1 (node/physics overhead) or Hurdle 5 (no culling) |
| Frame rate drops sharply specifically when the two armies clash | Hurdle 2 (target-acquisition re-sort) |
| Stuttering specifically during/right after issuing a large group move order | Hurdle 3 (`movement_group` scan) |
| Multiplayer feels fine solo but stutters/lags specifically with a second peer connected during combat | Hurdle 7 (RPC volume) — confirms it's networking, not CPU |
| A saved game fails to load correctly, or units end up with wrong attack targets after loading | Hurdle 8 (position-key collision) — treat this as a real bug report, not a fluke |
| Everything is smooth until you add a `NavigationRegion2D` to a map | Hurdle 6 — you've found the concurrency cost, now it's worth investigating for real |

---

## Common Mistakes to Avoid

**Building any of this before the stress test proves it's needed.** This entire document is a hypothesis set, not a backlog. Profile first.

**Fixing Hurdle 6 (navigation) preemptively "since you're already touching movement code."** It's explicitly not a current problem — don't introduce navmesh complexity until a real scenario actually needs obstacle-aware routing.

**Testing multiplayer scaling (Hurdle 7) before solo scaling.** If you test both at once and see a slowdown, you won't know which layer it came from. `stress_test_map.md` already scopes this — solo first.

**Treating this as a rewrite.** Every hurdle above is either a small localized change to existing code (1 file, sometimes 1 function) or clearly marked as genuinely new (Hurdle 1's activity manager, Hurdle 6's navmesh work). Nothing here calls for restructuring `Unit.gd` or the state machine wholesale.
