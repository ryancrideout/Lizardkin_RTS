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
