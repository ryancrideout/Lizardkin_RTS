extends GutTest

const ORDER := SpawnWave.Order

func _rng(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	return rng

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

func test_pick_order_follows_the_weights():
	var weights := {ORDER.SEEK: 40.0, ORDER.PATROL: 40.0, ORDER.ATTACK_MOVE: 15.0, ORDER.IDLE: 5.0}
	var rng := _rng(12345)
	var counts := {}
	for i in 10000:
		var order := SpawnWave.pick_order(weights, rng)
		counts[order] = counts.get(order, 0) + 1
	assert_almost_eq(counts.get(ORDER.SEEK, 0) / 10000.0, 0.40, 0.03)
	assert_almost_eq(counts.get(ORDER.PATROL, 0) / 10000.0, 0.40, 0.03)
	assert_almost_eq(counts.get(ORDER.ATTACK_MOVE, 0) / 10000.0, 0.15, 0.03)
	assert_almost_eq(counts.get(ORDER.IDLE, 0) / 10000.0, 0.05, 0.03)

func test_zero_weight_is_never_picked():
	var weights := {ORDER.SEEK: 1.0, ORDER.PATROL: 0.0}
	var rng := _rng(1)
	for i in 1000:
		assert_eq(SpawnWave.pick_order(weights, rng), ORDER.SEEK)

func test_no_weights_is_idle():
	assert_eq(SpawnWave.pick_order({}, _rng(1)), ORDER.IDLE)

func test_all_zero_weights_is_idle():
	assert_eq(SpawnWave.pick_order({ORDER.SEEK: 0.0, ORDER.PATROL: 0.0}, _rng(1)), ORDER.IDLE)

func test_same_seed_same_picks():
	var weights := {ORDER.SEEK: 40.0, ORDER.PATROL: 40.0, ORDER.ATTACK_MOVE: 15.0, ORDER.IDLE: 5.0}
	var a := _rng(99)
	var b := _rng(99)
	for i in 50:
		assert_eq(SpawnWave.pick_order(weights, a), SpawnWave.pick_order(weights, b))
