extends GutTest

# LanDiscovery's beacon parsing and game list, without opening any sockets.

var lan: LanDiscovery

func before_each():
	lan = LanDiscovery.new()
	add_child_autofree(lan)

func _beacon(overrides := {}) -> Dictionary:
	var beacon := {
		"game_name": "Host's game",
		"host": "Host",
		"map": "Multiplayer Test Map",
		"mode": 1,
		"players": 1,
		"max_players": 2,
		"port": 8910,
		"version": "0.7.0-dev.1",
	}
	beacon.merge(overrides, true)
	return beacon

func _packet(data) -> PackedByteArray:
	return JSON.stringify(data).to_utf8_buffer()

func _entry(overrides := {}) -> Dictionary:
	return lan.parse_beacon(_packet(_beacon(overrides)), "192.168.1.20")

# --- Parsing -----------------------------------------------------------------

func test_valid_beacon_becomes_an_entry_with_the_sender_address():
	var entry := _entry()
	assert_eq(entry.game_name, "Host's game")
	assert_eq(entry.address, "192.168.1.20")

func test_numbers_come_back_as_ints():
	var entry := _entry()
	assert_eq(typeof(entry.mode), TYPE_INT, "JSON gives floats; MODE_NAMES needs int keys")
	assert_eq(typeof(entry.port), TYPE_INT)
	assert_eq(entry.port, 8910)

func test_garbage_is_ignored():
	assert_eq(lan.parse_beacon("not json at all".to_utf8_buffer(), "1.2.3.4"), {})

func test_json_that_is_not_an_object_is_ignored():
	assert_eq(lan.parse_beacon(_packet([1, 2, 3]), "1.2.3.4"), {})

func test_beacon_missing_a_field_is_ignored():
	var beacon := _beacon()
	beacon.erase("version")
	assert_eq(lan.parse_beacon(_packet(beacon), "1.2.3.4"), {})

func test_oversized_packet_is_ignored():
	var huge := _beacon({"game_name": "x".repeat(LanDiscovery.MAX_PACKET_SIZE)})
	assert_eq(lan.parse_beacon(_packet(huge), "1.2.3.4"), {})

# --- The list ----------------------------------------------------------------

func test_new_game_counts_as_a_change():
	assert_true(lan._record(_entry(), 1000))
	assert_eq(lan.get_games().size(), 1)

func test_same_beacon_again_is_not_a_change():
	lan._record(_entry(), 1000)
	assert_false(lan._record(_entry(), 2000), "a repeat beacon must not rebuild Find Game's list")

func test_player_count_change_is_a_change():
	lan._record(_entry(), 1000)
	assert_true(lan._record(_entry({"players": 2}), 2000))
	assert_eq(lan.get_games()[0].players, 2)

func test_two_hosts_on_one_machine_are_two_games():
	lan._record(_entry(), 1000)
	lan._record(_entry({"port": 8920}), 1000)
	assert_eq(lan.get_games().size(), 2)

func test_game_is_kept_until_the_timeout():
	lan._record(_entry(), 1000)
	assert_false(lan._prune(1000 + LanDiscovery.TIMEOUT_MSEC))
	assert_eq(lan.get_games().size(), 1)

func test_game_is_dropped_after_the_timeout():
	lan._record(_entry(), 1000)
	assert_true(lan._prune(1000 + LanDiscovery.TIMEOUT_MSEC + 1))
	assert_eq(lan.get_games().size(), 0)

func test_a_fresh_beacon_resets_the_timeout():
	lan._record(_entry(), 1000)
	lan._record(_entry(), 3500)
	assert_false(lan._prune(5000), "heard from 1.5 s ago")
