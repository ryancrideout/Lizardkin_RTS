extends GutTest

func _wave(first: float, every: float, last: float) -> SpawnWave:
	var wave := SpawnWave.new()
	wave.first = first
	wave.every = every
	wave.last = last
	return wave

func test_once_has_no_next():
	assert_eq(SpawnWave.next_due(_wave(20, 0, 0), 20), INF)

func test_repeats_every():
	assert_eq(SpawnWave.next_due(_wave(20, 15, 0), 20), 35.0)

func test_stops_after_last():
	assert_eq(SpawnWave.next_due(_wave(20, 15, 40), 35), INF)

func test_spawns_exactly_at_last():
	assert_eq(SpawnWave.next_due(_wave(20, 10, 40), 30), 40.0)
