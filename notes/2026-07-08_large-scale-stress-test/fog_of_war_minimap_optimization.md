# Fog of War / Minimap Optimization Pass (2026-08-02)

**Status:** Exploratory — proposed fixes with code sketches, not yet applied. Written because the developer reports `StressTestMap` has become "painfully slow" since Fog of War and the Minimap were added, undermining its usefulness as a stress-test scenario right when it's needed again.
**Phase:** Phase 6 (Fog of War / Minimap) work colliding with Phase 5's stress-test map. This doc is the reconciliation.
**Relates to:** `scaling_architecture_notes.md` (the original ranked hurdle list — written 2026-07-08, **before Fog of War or the Minimap existed**, so it has zero visibility into what's now very likely the dominant new cost) and `first_playtest_findings.md` (re-verified below: two of its optimization findings are still un-fixed in the current code, independent of anything Fog of War related).

---

## Why this doc exists

`scaling_architecture_notes.md` ranked its hurdles by reading the codebase as it existed 2026-07-08. Fog of War (`src/player/FogOfWar.gd`) and the Minimap (`ui/Minimap.gd`) didn't exist yet — they were speculative future work, explicitly called out as out-of-scope in `general_feedback.md` ("a real minimap — this map is groundwork/motivation for one, not the implementation"). Both have since been built, and both turn out to carry real per-tick cost that the original ranked list has no way to have anticipated. This doc covers those two systems specifically, plus a quick re-check of two previously-identified hurdles that turned out to still be un-fixed in the current code — worth bundling into the same pass since fixing one (closest-enemy scanning) is exactly what the developer already recalled as a likely culprit.

---

## Ranked Hurdles

### 1. `FogOfWar._rebuild_fog_texture()` rebuilds the entire fog grid from scratch, every 0.2s, unconditionally

**Current behavior** (`src/player/FogOfWar.gd:77-95`):
```gdscript
func _rebuild_fog_texture() -> void:
	var image := Image.create_empty(grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8)
	for y in grid_size.y:
		for x in grid_size.x:
			var cell := Vector2i(x, y)
			var color: Color
			if currently_visible_cells.has(cell):
				color = VISIBLE_COLOR
			elif explored_cells.has(cell):
				color = EXPLORED_COLOR
			else:
				color = UNEXPLORED_COLOR
			image.set_pixel(x, y, color)
	if fog_texture == null:
		fog_texture = ImageTexture.create_from_image(image)
	else:
		fog_texture.update(image)
	queue_redraw()
```
This runs from `_on_update_timer_timeout()` (`FogOfWar.gd:40-44`) on a `Timer` set to `wait_time = 0.2` (`Player.tscn:34`) — 5 times per second. Every single call allocates a brand-new `Image` and calls `Image.set_pixel()` once per grid cell, regardless of whether that cell's fog state actually changed since the last tick. On the stress-test map (252×252 tiles, per `first_playtest_findings.md`'s Finding 1), `grid_size` is 252×252 = **63,504 `set_pixel()` calls, every 0.2 seconds, from one function** — and `Image.set_pixel()` is a per-call bounds-checked, format-aware operation in Godot, not a raw memory write, so this cost is real, not just a big-O curiosity.

**Why it's a hurdle now, specifically:** this is new since the last architecture pass, runs on a fixed wall-clock timer (not gated by unit count, combat, or camera position), and — critically — its cost is **structurally wasted** almost every tick. `explored_cells` only ever grows (nothing un-explores a tile once seen), so a cell's rendered color can only actually change in one of two ways per tick: it just entered `currently_visible_cells` (transitions to `VISIBLE_COLOR`), or it just left `currently_visible_cells` (transitions to `EXPLORED_COLOR`, since anything that was visible is by definition already in `explored_cells`). Every other cell — the vast majority of a 252×252 grid at any given moment, since unit vision circles cover a small fraction of a map that size — gets recomputed and re-written to the exact same color it already had.

**Proposed direction — track only cells whose visibility state actually changed since the last tick, and mutate one persistent `Image` in place instead of rebuilding one from scratch:**

```gdscript
# FogOfWar.gd — replace fog_texture with a persistent fog_image the update
# timer mutates in place; fog_texture is created from it once and .update()d
# thereafter, same as before.
var fog_image: Image = null

func initialize(team: int, initial_explored_cells: Dictionary = {}) -> void:
	local_team = team
	grid_size = Vector2i(ceili(GameManager.map_width / TILE_SIZE), ceili(GameManager.map_height / TILE_SIZE))
	explored_cells = initial_explored_cells.duplicate()
	fog_image = Image.create_empty(grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8)
	fog_image.fill(UNEXPLORED_COLOR)
	for cell in explored_cells:
		fog_image.set_pixel(cell.x, cell.y, EXPLORED_COLOR)
	fog_texture = ImageTexture.create_from_image(fog_image)
	if should_be_visible:
		update_timer.start()
		_on_update_timer_timeout()

func _on_update_timer_timeout() -> void:
	var team_units := _get_local_team_units()
	var previously_visible_cells := currently_visible_cells
	_stamp_vision(team_units)
	_update_enemy_unit_visibility(team_units)
	_update_fog_texture(previously_visible_cells)

func _stamp_vision(team_units: Array) -> void:
	currently_visible_cells = {}
	for unit in team_units:
		if not is_instance_valid(unit):
			continue
		var center_cell := Vector2i(unit.global_position / TILE_SIZE)
		var radius_cells := int(ceil(unit.stats.vision_range / TILE_SIZE))
		for y in range(center_cell.y - radius_cells, center_cell.y + radius_cells + 1):
			for x in range(center_cell.x - radius_cells, center_cell.x + radius_cells + 1):
				var cell := Vector2i(x, y)
				if cell.x < 0 or cell.y < 0 or cell.x >= grid_size.x or cell.y >= grid_size.y:
					continue
				var cell_center := Vector2(cell) * TILE_SIZE + Vector2(TILE_SIZE, TILE_SIZE) / 2.0
				if cell_center.distance_to(unit.global_position) <= unit.stats.vision_range:
					currently_visible_cells[cell] = true
					explored_cells[cell] = true

# Replaces _rebuild_fog_texture(). Only touches pixels whose color actually
# changed since last tick, and skips the GPU upload entirely if nothing did.
func _update_fog_texture(previously_visible_cells: Dictionary) -> void:
	var dirty := false
	for cell in currently_visible_cells:
		if not previously_visible_cells.has(cell):
			fog_image.set_pixel(cell.x, cell.y, VISIBLE_COLOR)
			dirty = true
	for cell in previously_visible_cells:
		if not currently_visible_cells.has(cell):
			# Anything that was visible is already in explored_cells, so it
			# falls back to EXPLORED_COLOR, never back to UNEXPLORED_COLOR.
			fog_image.set_pixel(cell.x, cell.y, EXPLORED_COLOR)
			dirty = true
	if dirty:
		fog_texture.update(fog_image)
		queue_redraw()
```

`_draw()` is unchanged — it still just draws `fog_texture`. The per-tick cost is now proportional to how many cells actually crossed a visibility boundary since the last tick (roughly the perimeter of each unit's vision circle sweeping across new ground, not the circle's full area, and definitely not the whole map) — for a mostly-stationary or slow-moving army, this is a small fraction of the old 63,504-cell full rebuild, and ticks where nothing moved skip the texture upload entirely.

**Where it lives:** entirely inside `FogOfWar.gd` — no new files, no change to `Minimap.gd`'s `_draw()` (it just reads `fog_of_war_ref.fog_texture`, which still exists and updates the same way from the outside).

**Severity:** High — this is very likely the single biggest new cost, since it's a fixed per-tick tax proportional to total map grid size, running whether or not anything is actually happening on screen.

---

### 2. `FogOfWar` scans every unit in the game twice per tick, in two separate functions

**Current behavior** (`FogOfWar.gd:40-51` and `53-75`):
```gdscript
func _on_update_timer_timeout() -> void:
	var team_units := _get_local_team_units()
	_stamp_vision(team_units)
	_update_enemy_unit_visibility(team_units)
	_rebuild_fog_texture()

func _get_local_team_units() -> Array:
	var units := []
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit) and unit.unit_owner != null and unit.unit_owner.team == local_team:
			units.append(unit)
	return units

func _update_enemy_unit_visibility(team_units: Array) -> void:
	var currently_seen: Dictionary = {}
	for unit in team_units:
		for seen in unit.units_in_vision_range:
			if is_instance_valid(seen):
				currently_seen[seen] = true

	var next_visible_enemy_units: Dictionary = {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.unit_owner != null and unit.unit_owner.team == local_team:
			continue
		var should_show := currently_seen.has(unit)
		...
```
`get_tree().get_nodes_in_group("Unit")` is walked in full twice per tick — once to find this team's own units, once more to find every non-own-team unit to decide visibility on. At 400 units on the stress-test map that's 800 iterations per tick just to re-derive two lists that could come from one pass.

**Proposed direction — one pass, partitioned into two buckets:**
```gdscript
func _on_update_timer_timeout() -> void:
	var team_units := []
	var enemy_units := []
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.unit_owner != null and unit.unit_owner.team == local_team:
			team_units.append(unit)
		else:
			enemy_units.append(unit)
	var previously_visible_cells := currently_visible_cells
	_stamp_vision(team_units)
	_update_enemy_unit_visibility(team_units, enemy_units)
	_update_fog_texture(previously_visible_cells)
```
`_update_enemy_unit_visibility()`'s signature gains an `enemy_units: Array` parameter and iterates that directly instead of re-querying and re-filtering the whole "Unit" group; `_get_local_team_units()` is removed, folded into the single pass above.

**Where it lives:** entirely inside `FogOfWar.gd`.

**Severity:** Medium — smaller than Hurdle 1, but free to fix in the same pass since it's the same function.

---

### 3. `Minimap._draw()` re-resolves each unit's blip color from its shader material, every redraw, for every visible unit

**Current behavior** (`ui/Minimap.gd:44-74`), redrawing on a `Timer` set to `wait_time = 0.15` (`CommandCardUI.tscn:46` — ~6.7 times/second):
```gdscript
for unit in get_tree().get_nodes_in_group("Unit"):
	...
	var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
	if color_option == null:
		continue
	blip_color = color_option.material.get_shader_parameter("base_color")
	...
```
A unit's `player_color` never changes mid-match, so `PlayerColorRegistry.get_option(...)` plus a `get_shader_parameter()` read is being redone for the same result, per unit, every single redraw.

**Proposed direction — resolve each color once and cache it, keyed by the color string:**
```gdscript
# Minimap.gd
var _blip_color_cache: Dictionary = {}

func _get_blip_color(player_color: String) -> Variant:
	if _blip_color_cache.has(player_color):
		return _blip_color_cache[player_color]
	var color_option = PlayerColorRegistry.get_option(player_color)
	if color_option == null:
		return null
	var resolved = color_option.material.get_shader_parameter("base_color")
	_blip_color_cache[player_color] = resolved
	return resolved
```
`_draw()`'s call site becomes `var blip_color = _get_blip_color(unit.unit_owner.player_color)` (skip the unit via `continue` if `null`, same as today). Cache is small — bounded by the number of distinct player colors in the match, not unit count — and never needs invalidating since colors are fixed once assigned.

**Where it lives:** entirely inside `Minimap.gd`.

**Severity:** Low-medium — smaller cost per call than Hurdles 1-2, but free to fix and compounds at the redraw's ~6.7Hz cadence.

---

### 4. Quick, zero-risk lever: both new update timers are more frequent than they visually need to be

**Current behavior:** `FogOfWar`'s `UpdateTimer` fires every 0.2s (`Player.tscn:34`); `Minimap`'s `RedrawTimer` fires every 0.15s (`CommandCardUI.tscn:46`). Neither interval is tied to any measured visual requirement — they're both fog-of-war/minimap-style displays where a human eye won't perceive the difference between updating 5x/second and, say, 2-3x/second.

**Proposed direction:** as a cheap experiment independent of (and stackable with) Hurdles 1-3, try raising both to something like `0.3`-`0.4s` and see how it looks/feels before or alongside the incremental-update fixes above. This is a one-line `.tscn` value change each, fully reversible, and worth trying first since it costs nothing to test.

**Where it lives:** `Player.tscn` (`FogOfWar/UpdateTimer.wait_time`), `CommandCardUI.tscn` (`HBoxContainer/MinimapPanel/RedrawTimer.wait_time`).

**Severity:** Low effort, uncertain-but-nonzero payoff — do this as a quick experiment, not a substitute for Hurdles 1-3.

---

## Re-confirmed still-open hurdles from `scaling_architecture_notes.md` / `first_playtest_findings.md`

Checked directly against the current code today, since the developer specifically recalled "units scan for enemies every tick" — this is still real and unfixed, independent of anything Fog-of-War related:

### 5. `Unit.closest_enemy()` still re-sorts `possible_targets` from scratch every physics tick — CONFIRMED STILL OPEN

**Current behavior** (`src/units/Unit.gd:222-225`), unchanged since the original finding:
```gdscript
func closest_enemy():
	if possible_targets.size() > 0:
		possible_targets.sort_custom(_is_a_closer_than_b)
		return possible_targets[0]
	else:
		return null
```
Called from `UnitStateMachine._get_transition()` every physics tick (60/sec), for every unit, in most states — including idle. This is exactly the "units scan for enemies every tick" cost recalled from the earlier pass, and it's still there.

**Fix — unchanged from the original design, cache the sort and only redo it when `possible_targets` actually changes:**
```gdscript
# Unit.gd
var _cached_closest_enemy = null

func closest_enemy():
	return _cached_closest_enemy

func _refresh_closest_enemy() -> void:
	if possible_targets.size() > 0:
		possible_targets.sort_custom(_is_a_closer_than_b)
		_cached_closest_enemy = possible_targets[0]
	else:
		_cached_closest_enemy = null
```
Call `_refresh_closest_enemy()` at the end of `_on_VisionRange_body_entered()` and `_on_VisionRange_body_exited()` (`Unit.gd:195-207`, both already only fire on a real membership change) — that's it, no other call site needs to change, since `closest_enemy()` is read-only everywhere else it's called (`closest_enemy_within_range()`, `UnitStateMachine.gd`). This also fixes the compounding issue that `closest_enemy_within_range()` calls `closest_enemy()` up to 3x per invocation — those become 3 cheap reads of a cached value instead of 3 full re-sorts.

**Severity:** High — most likely the single biggest CPU cost once combat density picks up, and the fix is small and fully contained to `Unit.gd`.

---

### 6. `movement_group` is still a linear-scan `Array` — CONFIRMED STILL OPEN

**Current behavior** (`Unit.gd:19,160`, `Player.gd:137`), unchanged since the original finding — `movement_group` is a plain `Array` (up to ~200 entries for a full-group move), and `_check_for_colliders_reaching_target()` does `for unit in movement_group` as an O(n) membership scan, every physics tick, for every moving unit.

**Fix — unchanged from the original design:** represent `movement_group` as a `Dictionary` keyed by instance, so the check becomes `movement_group.has(collider)` (O(1)) instead of a linear scan. See `scaling_architecture_notes.md` Hurdle 3 / `first_playtest_findings.md` Finding 6 for the full original writeup — not re-derived here since nothing about the fix itself has changed, only its status (still open).

**Severity:** Medium-high, specifically during large group moves — the stress test does this constantly.

---

### 7. Health bars still render unconditionally — CONFIRMED STILL OPEN, still free to fix

**Current behavior** (`src/components/HealthComponent.gd`), checked just now — the entire file is still just:
```gdscript
extends ProgressBar
class_name HealthComponent

func initialize_healthbar(health_value):
	value = health_value
	max_value = health_value

@rpc("any_peer", "call_local", "reliable")
func receive_damage(damage_value):
	value -= damage_value
```
No visibility gating exists anywhere — the original Finding 4 was never implemented. `Unit.select()`/`deselect()` (`Unit.gd`) still has the exact `$Selected.visible = true/false` pattern to copy.

**Severity:** Low impact on its own, but genuinely free — worth doing in the same pass as everything else here since it's a few lines with a pattern already sitting in the same file.

---

## Summary Table

| # | Hurdle | New/Pre-existing | Severity | Where it lives |
|---|---|---|---|---|
| 1 | Fog texture rebuilt from scratch every 0.2s, whole-grid | New (Fog of War) | High | `FogOfWar.gd` |
| 2 | Fog of War scans all units twice per tick | New (Fog of War) | Medium | `FogOfWar.gd` |
| 3 | Minimap re-resolves blip color from shader every redraw | New (Minimap) | Low-medium | `Minimap.gd` |
| 4 | Fog/Minimap timers more frequent than visually needed | New (both) | Low effort, try first | `Player.tscn`, `CommandCardUI.tscn` |
| 5 | `closest_enemy()` unthrottled re-sort every physics tick | Pre-existing, still open | High | `Unit.gd` |
| 6 | `movement_group` linear-scan `Array` | Pre-existing, still open | Medium-high | `Unit.gd`, `Player.gd` |
| 7 | Health bars render unconditionally | Pre-existing, still open | Low, free | `HealthComponent.gd` |

---

## Suggested Order of Operations

1. **Try Hurdle 4 first** (bump both timer intervals) — a one-line experiment each, zero risk, gives an immediate read on how much of the slowdown is fog/minimap-update frequency vs. per-call cost.
2. **Fix Hurdle 5 (`closest_enemy()` caching)** — independent of everything else, small, and the thing already suspected as a cause going into this pass.
3. **Fix Hurdle 1 (incremental fog texture update)** — the most likely single biggest new cost; do this before judging whether anything else is still needed.
4. **Fold Hurdle 2 (merge Fog of War's duplicate unit scan) into the same pass as Hurdle 1** — same file, same functions being touched anyway.
5. **Fix Hurdle 3 (Minimap blip color cache)** — independent, small, do any time.
6. **Fix Hurdle 6 (`movement_group` → `Dictionary`)** — independent of the fog/minimap work, do whenever `Unit.gd`/`Player.gd` is next open.
7. **Fix Hurdle 7 (health bar visibility)** — fully isolated, zero interaction with anything else here, do any time.
8. **Re-test the stress-test map** after 2-4 before deciding whether the remaining `scaling_architecture_notes.md` hurdles (per-unit node overhead, offscreen culling) are actually still worth pursuing — a good chunk of "painfully slow" may turn out to be these two new systems, not a need for the bigger architectural work (pooling, activity tiering) that doc explicitly said to defer until proven necessary.

---

## Signals to Watch For

| What you observe after fixing 1-7 | Most likely remaining cause |
|---|---|
| Still slow even with fog of war and minimap panels closed/hidden (if that's ever possible) or with a tiny map | `scaling_architecture_notes.md` Hurdle 1 (per-unit node/physics overhead) — the bigger, deliberately-deferred architectural item |
| Fine when idle, drops sharply specifically when armies clash | Confirms Hurdle 5 was the right first fix, or that something combat-specific remains |
| Fine in small maps, degrades specifically as map size grows | Fog texture cost (Hurdle 1) scales with grid size, not unit count — a strong signal it's this specifically |
| Stutter specifically on large group-move orders | Hurdle 6 (`movement_group`) |

---

## Common Mistakes to Avoid

**Building the deferred `scaling_architecture_notes.md` items (pooling, activity tiering, navmesh avoidance) before confirming Hurdles 1-7 above aren't the whole story.** Those remain genuinely speculative and this doc doesn't change that — Fog of War/Minimap turning out to be the dominant new cost is a plausible full explanation for "got painfully slow after adding minimap and fog of war," worth actually testing before reaching for bigger architecture.

**Treating Hurdle 1's fix as a resolution-reduction hack instead of what it actually is.** The incremental-update approach doesn't lower fog visual fidelity at all — it draws the exact same final image, just without redoing unchanged pixels. If it's not enough on its own, a coarser fog grid (fewer, larger cells) is a legitimate separate lever to reach for next — but it's a visible fidelity trade-off, so don't reach for it until the incremental fix alone is confirmed insufficient.

---

## Where to Look Next — Simulation LOD (noted early, ahead of profiling, by the developer's own choice)

**Added 2026-08-02.** Everything above this line follows the doc's own "profile first" philosophy. This entry is a deliberate, acknowledged exception: the developer wants to flag **Simulation LOD** (distance/relevance-based throttling of unit AI update frequency — the same category as `scaling_architecture_notes.md` Hurdle 1's "activity tiering" idea, and a well-established pattern in the genre, e.g. Supreme Commander's explicit use of simulation LOD to hit large unit counts) as something worth building **as its own intellectual exercise**, independent of whether Hurdles 1-7 above turn out to be sufficient. Recorded here as a pointer, not a design — the actual proposed shape (a new `UnitActivityManager` autoload, periodic distance/combat-involvement checks, toggling `set_physics_process(false)`/`set_process(false)`) is already written up in `scaling_architecture_notes.md` Hurdle 1.

**Two correctness traps worth designing around from the start, not discovering later:**

1. **Disabling `_physics_process()` doesn't disable the physics engine.** A culled unit's `VisionRange`/`MouseDetection` `Area2D`s keep emitting enter/exit signals regardless of whether the unit's own script is processing — so a paused unit can have an enemy walk into range and simply never react until reactivated. That's correct LOD behavior, but the reactivation trigger set (taking damage, an enemy entering vision, a nearby ally dying, etc.) needs to be complete, or it reads as "my units just stood there" rather than an intentional optimization.
2. **Camera position is inherently per-client.** If "is this unit relevant" ever depends on whose screen it's on, that's fine for single-player or a presentation-layer decision, but this project's multiplayer authority model already has known rough edges (per-peer independent state decisions, deferred to Phase 8 — see `known_bugs_and_debt` memory). Worth deciding up front whether LOD gates anything authoritative before it's built, even if it only ever ships for single-player.

**Not a substitute for profiling Hurdles 1-7 first** — this is being pursued because it sounds fun and the developer judges it low-risk to the game (a reasonable read, per the two traps above being design-time considerations, not reasons to avoid it), not because the stress test has proven it's the next bottleneck.

**Also flagged in the same conversation — replacing the custom raycast steering with `NavigationAgent2D`'s built-in RVO avoidance (`scaling_architecture_notes.md` Hurdle 6) is a strict upgrade in end state, but not in effort or risk to get there.** Full nuance recorded in that doc's Hurdle 6 section (added 2026-08-02) — short version: fewer nodes per unit and a likely-free fix for the known idle-vs-moving circling bug, but it's a genuine rewrite of `Unit.gd`'s movement control flow (a `velocity_computed` callback instead of imperative raycast steering), needs real RVO parameter tuning that can look worse before better at this map's unit density, and has an untested interaction with the existing `Utility.flock_movement()` formation-offset system. Don't reach for it expecting a costless swap.
