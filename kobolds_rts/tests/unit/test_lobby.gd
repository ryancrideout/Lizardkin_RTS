extends GutTest

# NetworkManager's host-side lobby. On the offline peer is_server() is true, so these
# run exactly as they would on the host. sync_lobby.rpc() has no remote peers to reach.

func before_each():
	GameManager.Players = {}
	NetworkManager.match_settings = NetworkManager.DEFAULT_MATCH_SETTINGS.duplicate()
	NetworkManager.phase = NetworkManager.Phase.NONE

func after_each():
	GameManager.Players = {}
	NetworkManager.match_settings = NetworkManager.DEFAULT_MATCH_SETTINGS.duplicate()
	NetworkManager.phase = NetworkManager.Phase.NONE
	NetworkManager._loaded_peers.clear()
	NetworkManager._pending_joins.clear()

func test_players_get_slots_and_teams_in_join_order():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager._add_player(300, "B", "orange")
	assert_eq(GameManager.Players.size(), 3)
	assert_eq(GameManager.Players[1].player_id, 0)
	assert_eq(GameManager.Players[200].player_id, 1)
	assert_eq(GameManager.Players[300].player_id, 2)
	assert_eq(GameManager.Players[300].team, 2, "Head-to-Head default: own team")

func test_entry_is_keyed_by_network_id():
	NetworkManager._add_player(200, "A", "orange")
	assert_eq(GameManager.Players[200].id, 200)

func test_same_peer_registering_twice_is_ignored():
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager._add_player(200, "Impostor", "red")
	assert_eq(GameManager.Players.size(), 1)
	assert_eq(GameManager.Players[200].name, "A")

func test_set_player_team_changes_only_that_player():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager.set_player_team(200, 0)
	assert_eq(GameManager.Players[200].team, 0)
	assert_eq(GameManager.Players[1].team, 0)
	assert_eq(GameManager.Players[200].player_id, 1, "team change leaves the slot alone")

func test_set_player_slot_changes_only_that_player():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager.set_player_slot(200, 0)
	assert_eq(GameManager.Players[200].player_id, 0, "Archon: shares the host's slot")
	assert_eq(GameManager.Players[1].player_id, 0)

func test_edits_for_unknown_peer_do_nothing():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager.set_player_team(999, 3)
	NetworkManager.set_player_slot(999, 3)
	assert_eq(GameManager.Players.size(), 1)

func test_leaving_removes_the_player():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager._on_peer_disconnected(200)
	assert_false(GameManager.Players.has(200))

func test_new_player_after_a_leave_gets_a_free_slot():
	NetworkManager._add_player(1, "Host", "orange")    # slot 0
	NetworkManager._add_player(200, "A", "orange")     # slot 1
	NetworkManager._add_player(300, "B", "orange")     # slot 2
	NetworkManager._on_peer_disconnected(200)           # slot 1 is free
	NetworkManager._add_player(400, "C", "orange")
	assert_ne(GameManager.Players[400].player_id, GameManager.Players[300].player_id,
		"two players must not control the same slot by accident")
	assert_eq(GameManager.Players[400].player_id, 1, "takes the lowest free slot")

func _two_player_lobby() -> void:
	NetworkManager._loaded_peers.clear()
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")

func test_match_waits_for_every_peer():
	_two_player_lobby()
	assert_false(NetworkManager._mark_loaded(1))
	assert_true(NetworkManager._mark_loaded(200))

func test_repeated_report_does_not_count_twice():
	_two_player_lobby()
	NetworkManager._mark_loaded(1)
	assert_false(NetworkManager._mark_loaded(1))

func test_report_from_a_peer_not_in_the_lobby_does_not_count():
	_two_player_lobby()
	NetworkManager._mark_loaded(1)
	assert_false(NetworkManager._mark_loaded(999))

func test_co_op_puts_everyone_on_team_0_with_own_slots():
	NetworkManager.match_settings.mode = MapInfo.Mode.CO_OP
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	assert_eq(GameManager.Players[1].team, 0)
	assert_eq(GameManager.Players[200].team, 0)
	assert_eq(GameManager.Players[1].player_id, 0)
	assert_eq(GameManager.Players[200].player_id, 1)

func test_archon_puts_everyone_on_slot_0_and_team_0():
	NetworkManager.match_settings.mode = MapInfo.Mode.ARCHON
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	assert_eq(GameManager.Players[200].player_id, 0, "shares the host's units")
	assert_eq(GameManager.Players[200].team, 0)

func test_set_mode_reapplies_defaults_to_everyone():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager._add_player(200, "A", "orange")
	NetworkManager.set_mode(MapInfo.Mode.ARCHON)
	assert_eq(GameManager.Players[200].player_id, 0)
	NetworkManager.set_mode(MapInfo.Mode.HEAD_TO_HEAD)
	assert_eq(GameManager.Players[1].player_id, 0, "host keeps slot 0")
	assert_eq(GameManager.Players[200].player_id, 1)
	assert_eq(GameManager.Players[200].team, 1)

func test_set_mode_is_stored_in_match_settings():
	NetworkManager._add_player(1, "Host", "orange")
	NetworkManager.set_mode(MapInfo.Mode.CO_OP)
	assert_eq(NetworkManager.match_settings.mode, MapInfo.Mode.CO_OP)

func test_map_registry_finds_map_by_scene_path():
	var map := MapRegistry.get_map_by_scene_path("res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn")
	assert_not_null(map)
	assert_true(map.for_multiplayer)
	assert_null(MapRegistry.get_map_by_scene_path("res://nope.tscn"))

func test_new_settings_default_to_pvp_on_and_annihilation():
	assert_true(NetworkManager.DEFAULT_MATCH_SETTINGS.pvp_enabled)
	assert_eq(NetworkManager.DEFAULT_MATCH_SETTINGS.win_condition, MatchController.WinCondition.ANNIHILATION)

# --- Refusing joins ----------------------------------------------------------

const TEST_MAP_PATH := "res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn"  # max_players = 2

func _open_lobby() -> void:
	NetworkManager.match_settings.map_path = TEST_MAP_PATH
	NetworkManager.phase = NetworkManager.Phase.LOBBY
	NetworkManager._add_player(1, "Host", "")

func test_join_is_accepted_in_an_open_lobby():
	_open_lobby()
	assert_eq(NetworkManager._join_refusal(NetworkManager.game_version), "")

func test_join_is_refused_on_a_version_mismatch():
	_open_lobby()
	assert_string_contains(NetworkManager._join_refusal("some-other-build"), "version")

func test_version_is_checked_before_anything_else():
	_open_lobby()
	NetworkManager.phase = NetworkManager.Phase.IN_MATCH
	assert_string_contains(NetworkManager._join_refusal("some-other-build"), "version",
		"a different build gets the version message, not 'already started'")

func test_join_is_refused_once_the_match_is_loading():
	_open_lobby()
	NetworkManager.phase = NetworkManager.Phase.LOADING
	assert_eq(NetworkManager._join_refusal(NetworkManager.game_version), "That game has already started.")

func test_join_is_refused_when_the_lobby_is_full():
	_open_lobby()
	NetworkManager._add_player(200, "A", "")
	assert_eq(NetworkManager._join_refusal(NetworkManager.game_version), "That game is full.")

func test_join_request_name_is_trimmed_and_defaulted():
	var long_name := NetworkManager._sanitize_join({"name": "  An Extremely Long Player Name  ", "color": "3"})
	assert_eq(long_name.name.length(), NetworkManager.MAX_NAME_LENGTH)
	assert_eq(long_name.color, "3")
	var empty := NetworkManager._sanitize_join({})
	assert_eq(empty.name, "Player")
	assert_eq(empty.color, "")

# --- Duplicate colors --------------------------------------------------------

func _color(index: int) -> String:
	return PlayerColorRegistry.options[index].id

func test_a_free_color_is_kept():
	NetworkManager._add_player(1, "Host", _color(0))
	NetworkManager._add_player(200, "A", _color(5))
	assert_eq(GameManager.Players[200].color, _color(5))

func test_a_taken_color_moves_to_the_first_free_one():
	NetworkManager._add_player(1, "Host", _color(0))
	NetworkManager._add_player(200, "A", _color(0))
	assert_eq(GameManager.Players[1].color, _color(0), "the first pick keeps it")
	assert_eq(GameManager.Players[200].color, _color(1))

func test_an_unknown_color_becomes_a_real_one():
	NetworkManager._add_player(1, "Host", "not-a-color")
	assert_eq(GameManager.Players[1].color, _color(0))

func test_a_color_frees_up_when_its_player_leaves():
	NetworkManager._add_player(1, "Host", _color(0))
	NetworkManager._add_player(200, "A", _color(1))
	NetworkManager._on_peer_disconnected(200)
	NetworkManager._add_player(300, "B", _color(1))
	assert_eq(GameManager.Players[300].color, _color(1))

# --- Leaving during loading --------------------------------------------------

func test_a_peer_leaving_during_loading_starts_the_match_for_the_rest():
	_two_player_lobby()
	NetworkManager.phase = NetworkManager.Phase.LOADING
	NetworkManager._mark_loaded(1)
	NetworkManager._on_peer_disconnected(200)  # 200 never loaded
	assert_eq(NetworkManager.phase, NetworkManager.Phase.IN_MATCH,
		"the host starts the match instead of waiting forever")

func test_a_peer_leaving_the_lobby_does_not_start_anything():
	_two_player_lobby()
	NetworkManager.phase = NetworkManager.Phase.LOBBY
	NetworkManager._on_peer_disconnected(200)
	assert_eq(NetworkManager.phase, NetworkManager.Phase.LOBBY)
