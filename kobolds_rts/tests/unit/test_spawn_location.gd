extends GutTest

func _location() -> SpawnLocation:
	var location: SpawnLocation = autofree(SpawnLocation.new())
	location.position = Vector2(300, 200)
	return location

func test_grid_is_centered_on_the_location():
	var location := _location()
	var positions := location.grid_positions(4)
	var center := Vector2.ZERO
	for p in positions:
		center += p
	assert_almost_eq(center / 4.0, location.position, Vector2(0.01, 0.01))

func test_ring_keeps_its_distance():
	var location := _location()
	for p in location.ring_positions(6, 80.0):
		assert_almost_eq(p.distance_to(location.position), 80.0, 0.01)

func test_zero_units_means_no_positions():
	assert_true(_location().grid_positions(0).is_empty())
