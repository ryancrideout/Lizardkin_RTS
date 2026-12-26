extends RefCounted

class_name SpawnPlacement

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
const MAX_RINGS := 20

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
