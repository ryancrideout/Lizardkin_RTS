extends GutTest

const LIZARDKIN := preload("res://src/units/lizardkin/Lizardkin.tscn")
const SCOUT := preload("res://src/units/lizardkin_scout/LizardkinScout.tscn")

var _built: Array = []

func after_each():
	# build_units() returns nodes that were never added to the tree. Free them so GUT
	# doesn't report orphans.
	for unit in _built:
		if is_instance_valid(unit):
			unit.free()
	_built = []

func _start_location(slot: int, force: Dictionary, columns := 4) -> StartLocation:
	var location: StartLocation = autofree(StartLocation.new())
	location.slot = slot
	location.columns = columns
	location.spacing = Vector2(24, 24)
	var starting_force := StartingForce.new()
	starting_force.units.assign(force)
	location.starting_force = starting_force
	return location

func _build(location: StartLocation) -> Array:
	_built = location.build_units()
	return _built

func test_builds_the_right_count():
	var units := _build(_start_location(0, {LIZARDKIN: 6, SCOUT: 2}))
	assert_eq(units.size(), 8)

func test_no_force_builds_nothing():
	var location: StartLocation = autofree(StartLocation.new())
	location.starting_force = null
	assert_eq(_build(location).size(), 0)

func test_units_get_the_slot_as_player_id():
	var units := _build(_start_location(1, {LIZARDKIN: 2}))
	for unit in units:
		assert_eq(unit.player_id, 1)

func test_names_are_predictable_and_ordered():
	var units := _build(_start_location(0, {LIZARDKIN: 2, SCOUT: 1}))
	var names := units.map(func(u): return String(u.name))
	assert_eq(names, ["Slot0_Lizardkin_1", "Slot0_Lizardkin_2", "Slot0_LizardkinScout_1"])

func test_two_builds_are_identical():
	# Stand-in for "every peer builds the same thing".
	var location := _start_location(0, {LIZARDKIN: 6, SCOUT: 2})
	var first: Array = location.build_units()
	var second: Array = location.build_units()
	for i in first.size():
		assert_eq(first[i].name, second[i].name)
		assert_eq(first[i].position, second[i].position)
	_built = first + second

func test_grid_is_centered_on_the_location():
	var location := _start_location(0, {LIZARDKIN: 8}, 4)
	location.position = Vector2(500, 300)
	var units := _build(location)
	var sum := Vector2.ZERO
	for unit in units:
		sum += unit.position
	assert_almost_eq(sum / units.size(), location.position, Vector2(0.01, 0.01))

func test_no_two_units_share_a_spot():
	var units := _build(_start_location(0, {LIZARDKIN: 6, SCOUT: 2}))
	var spots := {}
	for unit in units:
		spots[unit.position] = true
	assert_eq(spots.size(), units.size())

func test_partial_last_row_grid_is_centered():
	var location := _start_location(0, {LIZARDKIN: 6}, 4)
	location.position = Vector2(500, 300)
	var units := _build(location)
	var min_pos: Vector2 = units[0].position
	var max_pos: Vector2 = units[0].position
	for unit in units:
		min_pos = min_pos.min(unit.position)
		max_pos = max_pos.max(unit.position)
	assert_almost_eq((min_pos + max_pos) / 2.0, location.position, Vector2(0.01, 0.01))
