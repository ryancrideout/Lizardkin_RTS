extends GutTest

const DesyncMonitorScript := preload("res://src/globals/DesyncMonitor.gd")

var monitor

func before_each():
	monitor = DesyncMonitorScript.new()

func after_each():
	monitor.free()

# One snapshot row: [health, state, position, command], the shape _snapshot() builds.
func _row(health := 100, state := 0, position := Vector2.ZERO, command := 0) -> Array:
	return [health, state, position, command]

func test_identical_snapshots_report_nothing():
	assert_eq(monitor._diff({"A": _row()}, {"A": _row()}).size(), 0)

func test_health_mismatch_reports_right_away():
	var problems = monitor._diff({"A": _row(100)}, {"A": _row(80)})
	assert_eq(problems.size(), 1)
	assert_string_contains(problems[0], "health")

func test_position_within_tolerance_is_fine():
	var problems = monitor._diff({"A": _row(100, 0, Vector2.ZERO)}, {"A": _row(100, 0, Vector2(30, 0))})
	assert_eq(problems.size(), 0)

func test_position_beyond_tolerance_reports():
	var problems = monitor._diff({"A": _row(100, 0, Vector2.ZERO)}, {"A": _row(100, 0, Vector2(50, 0))})
	assert_eq(problems.size(), 1)
	assert_string_contains(problems[0], "position")

func test_state_mismatch_for_one_tick_is_ignored():
	assert_eq(monitor._diff({"A": _row(100, 3)}, {"A": _row(100, 2)}).size(), 0)

func test_state_mismatch_two_ticks_in_a_row_reports():
	monitor._diff({"A": _row(100, 3)}, {"A": _row(100, 2)})
	var problems = monitor._diff({"A": _row(100, 3)}, {"A": _row(100, 2)})
	assert_eq(problems.size(), 1)
	assert_string_contains(problems[0], "STILL differs")
	assert_string_contains(problems[0], "ATTACKING", "prints names, not numbers")

func test_command_mismatch_two_ticks_in_a_row_reports():
	monitor._diff({"A": _row(100, 1, Vector2.ZERO, 2)}, {"A": _row(100, 0, Vector2.ZERO, 0)})
	var problems = monitor._diff({"A": _row(100, 1, Vector2.ZERO, 2)}, {"A": _row(100, 0, Vector2.ZERO, 0)})
	assert_eq(problems.size(), 1)
	assert_string_contains(problems[0], "ATTACK_MOVE")

func test_mismatch_that_cleared_starts_over():
	monitor._diff({"A": _row(100, 3)}, {"A": _row(100, 2)})   # differs
	monitor._diff({"A": _row(100, 3)}, {"A": _row(100, 3)})   # cleared
	var problems = monitor._diff({"A": _row(100, 3)}, {"A": _row(100, 2)})   # differs again
	assert_eq(problems.size(), 0, "not two ticks in a row")

func test_different_units_differing_on_consecutive_ticks_is_not_a_repeat():
	monitor._diff({"A": _row(100, 3), "B": _row()}, {"A": _row(100, 2), "B": _row()})
	var problems = monitor._diff({"A": _row(), "B": _row(100, 3)}, {"A": _row(), "B": _row(100, 2)})
	assert_eq(problems.size(), 0)

func test_unit_missing_on_client_reports():
	var problems = monitor._diff({"A": _row()}, {})
	assert_eq(problems.size(), 1)
	assert_string_contains(problems[0], "exists on host only")

func test_unit_missing_on_host_reports():
	var problems = monitor._diff({}, {"A": _row()})
	assert_eq(problems.size(), 1)
	assert_string_contains(problems[0], "exists on client only")
