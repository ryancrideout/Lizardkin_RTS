# Step 4: Don't spawn units on top of other units (2026-12-25)

**Branch:** `expedition_bridge_bounty` @ `ce07d7a`.
**The problem (dev, playtest):** a wave spawns exactly on its grid even if units are already standing there, so new units land on top of old ones. The likely case: in a busy fight you forget your reinforcements, they're still standing at the reinforcement spot when the next batch arrives, and the two batches stack.
**The fix:** before a group spawns, check each spot. If it's clear, use it. If not, search outward for the nearest clear, walkable spot.

**Dev's original note (2026-12-25, verbatim):**

> First of all, I noticed that when units spawn in, if there are existing units, the units can spawn directly on top of them. This causes issues, so what I would like there to be is a scan - if the spot is clear, spawn the unit. If it isn't clear, try to find a location nearby and spawn the unit in. The idea being that combat could be intense enough that players might forget about their reinforcements, so I think it's likely that they could "forget" about their reinforcements long enough for a new wave to spawn in.

---

## Part 0: My take

**Yes, and it's a small change in one place.** Two things make it cheap:

1. **Positions are already decided on the host only.** `BountyDirector._positions()` works them out, and `MapSpawner.spawn_units` receives them as plain numbers in the RPC. So the clear-spot search runs on the host alone, and clients just get the adjusted positions. There's no new networking and no risk of peers disagreeing. `MapSpawner` doesn't change.
2. **Every wave goes through `_positions()`**: neutral waves, reinforcements, starter rescues, the prisoner and the guard ring. One change covers them all.

**How it decides "clear":**

- **No other unit too close.** Units are 7.5 px circles, so two overlap when they're closer than 15 px. The check uses 20 px to leave a little air. The default grid spacing is 24, so a group's own spots never block each other.
- **On walkable ground.** That means the navmesh, the same one units path on. The search shouldn't move a unit into water or a boulder to get it out of a crowd. This also fixes a side problem for free: if part of a grid hangs over a shoreline, those spots now move onto land.

**How it searches:** rings around the blocked spot, 24 px apart, up to 10 rings (240 px out). It takes the first clear spot, starting from the closest ring, so a unit moves as little as possible. If nothing within 240 px is clear (the area is completely packed), it spawns on the original spot and logs a warning. That's the same "never drop a wave" rule `_pick_location` already follows.

**Why a separate helper class:** the search is pure geometry. Spots in, spots out, plus "is this point walkable?". As a static function with walkability passed in, GUT can test it without loading a map. The director only gathers the inputs (where nearby units are, and the navmesh check) and calls it.

**What I didn't choose:**

- **A physics query** (`intersect_shape`, the way `VisionComponent` does it) instead of comparing positions. It works, but it needs the right collision mask, and it still doesn't answer "is this walkable", because the ground isn't a physics body. The position list is simpler and easier to test.
- **Moving the whole group** to a free area instead of moving units one by one. That's nicer-looking in theory, but harder to get right next to walls and bridges. One by one, the group stays as close to the planned spot as it can.

**One thing this doesn't solve:** units that are *walking* into the spawn spot a moment later. This only clears the spot at the moment of spawning. Units already separate while moving, so that's fine.

---

## Part 1: New file `src/bounty/SpawnPlacement.gd`

```gdscript
class_name SpawnPlacement
extends RefCounted

# Host only (BountyDirector). Moves spawn spots off units already standing there, and off
# ground nobody can walk on. Pure: the caller passes in where units are and how to test
# the ground, so the GUT tests don't need a map. Same input, same output, so a fixed seed
# still replays the same run.

## Units are 7.5 px circles: closer than 15 px overlaps. 20 leaves a little air, and the
## default grid spacing (24) is wider, so a group's own spots never block each other.
const CLEARANCE := 20.0
## Distance between search rings. Matches the default grid spacing.
const STEP := 24.0
## Rings to try before giving up: 10 x 24 = 240 px out.
const MAX_RINGS := 10

# ideal: where the units would stand on an empty map (a grid or a ring), in spawn order.
# occupied: positions of living units near the spot. Only nearby ones matter (see reach()).
# is_walkable: Callable(Vector2) -> bool.
# Returns one position per ideal one, in the same order. Units placed earlier in the group
# count as occupied for the ones after them.
static func resolve(ideal: Array[Vector2], occupied: Array[Vector2], is_walkable: Callable) -> Array[Vector2]:
	var taken: Array[Vector2] = occupied.duplicate()
	var result: Array[Vector2] = []
	for spot in ideal:
		var placed := _nearest_clear(spot, taken, is_walkable)
		result.append(placed)
		taken.append(placed)
	return result

# How far from `center` a unit could matter to this group: the farthest ideal spot, plus
# the whole search, plus the clearance. Units farther out can't block anything.
static func reach(ideal: Array[Vector2], center: Vector2) -> float:
	var farthest := 0.0
	for spot in ideal:
		farthest = maxf(farthest, center.distance_to(spot))
	return farthest + MAX_RINGS * STEP + CLEARANCE

static func is_clear(spot: Vector2, taken: Array[Vector2], is_walkable: Callable) -> bool:
	# The cheap check first: the navmesh query costs more than a distance.
	for other in taken:
		if spot.distance_squared_to(other) < CLEARANCE * CLEARANCE:
			return false
	return is_walkable.call(spot)

# The spot itself if it's clear, otherwise the first clear point on the nearest ring.
static func _nearest_clear(spot: Vector2, taken: Array[Vector2], is_walkable: Callable) -> Vector2:
	if is_clear(spot, taken, is_walkable):
		return spot
	for ring in range(1, MAX_RINGS + 1):
		var radius := ring * STEP
		# About one candidate every STEP px around the ring, at least 6.
		var count := maxi(6, ceili(TAU * radius / STEP))
		for i in count:
			var candidate := spot + Vector2.RIGHT.rotated(TAU * i / count) * radius
			if is_clear(candidate, taken, is_walkable):
				return candidate
	push_warning("SpawnPlacement: nothing clear within %d px of %s, spawning on top" % [int(MAX_RINGS * STEP), spot])
	return spot
```

**Cost:** for each unit, a spot that's already clear costs one pass over the nearby units. A blocked spot costs up to a few hundred candidates in a packed crowd, each checked against the nearby units. That's only on the host, only when a wave fires, and only against units within `reach()`. It's fine at your current ~300 units. If a big late wave ever stutters the host, lower `MAX_RINGS` first.

---

## Part 2: `src/bounty/BountyDirector.gd`

### 2a. `_positions()`: the whole function

```gdscript
# Where each unit of the group stands: the location's grid (or ring), then moved off any
# unit already there and onto walkable ground (SpawnPlacement). Decided here on the host;
# MapSpawner sends the final positions to every peer, so clients never redo this.
func _positions(wave: SpawnWave, location: SpawnLocation) -> Array[Vector2]:
	var count := 0
	for scene in wave.units:
		count += wave.units[scene]
	var ideal: Array[Vector2]
	if wave.ring_radius > 0.0:
		ideal = location.ring_positions(count, wave.ring_radius)
	else:
		ideal = location.grid_positions(count)
	var center := location.global_position
	var nearby := _unit_positions_near(center, SpawnPlacement.reach(ideal, center))
	return SpawnPlacement.resolve(ideal, nearby, _is_walkable)
```

### 2b. Two new helpers, in the `# --- Helpers ---` section

```gdscript
# Every living unit within `reach`: players', neutrals and rescuables alike. Anything
# standing there blocks a spawn spot, whoever owns it.
func _unit_positions_near(center: Vector2, reach: float) -> Array[Vector2]:
	var result: Array[Vector2] = []
	var reach_squared := reach * reach
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit) or unit.is_dying():
			continue
		if center.distance_squared_to(unit.position) <= reach_squared:
			result.append(unit.position)
	return result

# On the navmesh (the one TileMapLayer bakes at load), so a spawned unit can walk away.
func _is_walkable(at: Vector2) -> bool:
	var nav_map := get_viewport().find_world_2d().navigation_map
	# Before the navigation server's first sync the map is empty and every point would
	# fail. A wave at time 0 can fire that early. Trust the location then.
	if NavigationServer2D.map_get_iteration_id(nav_map) == 0:
		return true
	return NavigationServer2D.map_get_closest_point(nav_map, at).distance_to(at) < 1.0
```

Notes on the second one:

- **Why not `_map.get_world_2d()`:** `BaseMap` extends `Node`, which has no `get_world_2d()`. That's a typed-call error, even though the map's root node really is a `Node2D`. `get_viewport().find_world_2d()` works from any node.
- **Why the iteration-id guard:** the navmesh is baked in `TileMapLayer._ready()`, but the navigation server only takes it in at the end of a physics frame. Wave rows at `first = 0` fire in the director's first physics frame, which can come before that sync. Without the guard, every spot fails the walkable check, every unit falls through to "spawning on top", and you'd get a warning per unit. The guard just skips the ground check in that one frame. Your hand-placed locations are on land anyway.
- **Why "within 1 px" means walkable:** `map_get_closest_point` returns the point itself when it's on the mesh, and the nearest edge point when it isn't. The mesh is baked with an 8 px agent margin, so a spot right against a wall also counts as unwalkable and gets nudged out a little. That's what you want.

`_is_walkable` is passed to `resolve()` as a Callable, just by name (`_is_walkable`, no parentheses).

### 2c. Nothing else changes

- `MapSpawner`: no change. It already spawns at exactly the positions it's given.
- `SpawnLocation`: no change. The editor dots still show the *planned* spots. In a match, units move off them only when something is in the way.
- `keep_clear_radius`: keep it. It's a different job. It keeps **neutral** waves from picking a location *next to* your army. This change handles the leftovers: your own forgotten reinforcements, idle neutrals, a fight passing through the spot.

---

## Part 3: Tests: `tests/unit/test_spawn_placement.gd`

```gdscript
extends GutTest

const C := SpawnPlacement.CLEARANCE

func _anywhere(_at: Vector2) -> bool:
	return true

func _spots(list: Array) -> Array[Vector2]:
	var result: Array[Vector2] = []
	result.assign(list)
	return result

func test_empty_ground_keeps_the_plan():
	var ideal := _spots([Vector2(100, 100), Vector2(124, 100)])
	assert_eq(SpawnPlacement.resolve(ideal, _spots([]), _anywhere), ideal)

func test_blocked_spot_moves_clear_of_the_unit():
	var blocker := Vector2(100, 100)
	var placed := SpawnPlacement.resolve(_spots([blocker]), _spots([blocker]), _anywhere)
	assert_gte(placed[0].distance_to(blocker), C)
	assert_lte(placed[0].distance_to(blocker), SpawnPlacement.MAX_RINGS * SpawnPlacement.STEP + 0.01)

func test_moves_only_as_far_as_it_has_to():
	# One blocker: the first ring (24 px) already has room.
	var blocker := Vector2(100, 100)
	var placed := SpawnPlacement.resolve(_spots([blocker]), _spots([blocker]), _anywhere)
	assert_almost_eq(placed[0].distance_to(blocker), SpawnPlacement.STEP, 0.01)

func test_group_members_dont_stack_on_each_other():
	# Two units planned on the same point (e.g. a ring of 1 plus a grid of 1).
	var spot := Vector2(100, 100)
	var placed := SpawnPlacement.resolve(_spots([spot, spot]), _spots([]), _anywhere)
	assert_gte(placed[0].distance_to(placed[1]), C)

func test_a_whole_grid_on_top_of_old_reinforcements():
	# The playtest case: a 2x2 batch lands exactly where the last batch is still standing.
	var grid := _spots([Vector2(0, 0), Vector2(24, 0), Vector2(0, 24), Vector2(24, 24)])
	var placed := SpawnPlacement.resolve(grid, grid, _anywhere)
	for p in placed:
		for old in grid:
			assert_gte(p.distance_to(old), C, "new unit at %s too close to %s" % [p, old])
	for i in placed.size():
		for j in range(i + 1, placed.size()):
			assert_gte(placed[i].distance_to(placed[j]), C)

func test_unwalkable_spot_moves_onto_walkable_ground():
	var land_only := func(at: Vector2) -> bool: return at.x >= 100.0
	var placed := SpawnPlacement.resolve(_spots([Vector2(90, 0)]), _spots([]), land_only)
	assert_gte(placed[0].x, 100.0)

func test_nowhere_clear_spawns_on_the_plan():
	var nowhere := func(_at: Vector2) -> bool: return false
	var spot := Vector2(100, 100)
	assert_eq(SpawnPlacement.resolve(_spots([spot]), _spots([]), nowhere)[0], spot)

func test_same_input_same_output():
	var crowd := _spots([Vector2(0, 0), Vector2(10, 5), Vector2(-8, 12), Vector2(20, -20)])
	var ideal := _spots([Vector2(0, 0), Vector2(24, 0), Vector2(48, 0)])
	assert_eq(SpawnPlacement.resolve(ideal, crowd, _anywhere),
		SpawnPlacement.resolve(ideal, crowd, _anywhere))

func test_reach_covers_the_farthest_spot_and_the_search():
	var ideal := _spots([Vector2(0, 0), Vector2(30, 40)])   # farthest is 50 out
	var expected := 50.0 + SpawnPlacement.MAX_RINGS * SpawnPlacement.STEP + C
	assert_almost_eq(SpawnPlacement.reach(ideal, Vector2.ZERO), expected, 0.01)
```

- `test_nowhere_clear_spawns_on_the_plan` prints the "nothing clear" warning on purpose. GUT shows it, but it doesn't fail the test.
- `_anywhere` is passed by name, the same way the director passes `_is_walkable`.

### By hand

1. **Forgotten reinforcements:** solo Bounty, don't touch your first reinforcements. When the second batch arrives (1:00 later), the two batches stand side by side, not stacked.
2. **Busy neutral spot:** drag a fight onto a neutral location (or set a wave to a single location) and watch a wave arrive. Units appear around the fight, not inside it.
3. **Prisoner and guards** still form the ring at 80 px, with the prisoner in the middle.
4. **Two instances:** after a crowded spawn, the client's units are in the same spots as the host's, and the desync monitor stays quiet. (They should match: the client is sent the host's final positions.)
5. **No warning spam** in the Output at 0:00 (the iteration-id guard). If you see "nothing clear … spawning on top" during normal play, a location is boxed in by terrain. Move it to more open ground.
