extends "res://tests/helpers/TestGame.gd"

# BaseMap._instantiate_players() and _apply_peer_left() with hand-built lobbies.
# Network id 1 is the local (offline) peer; any other id is a "remote" Player node.

const TARGET := Vector2(150, 150)

func _move() -> Dictionary:
	return Command.new(Command.Type.MOVE, TARGET, Time.get_ticks_msec()).to_dict()

func _paths(units: Array) -> Array[NodePath]:
	var paths: Array[NodePath] = []
	paths.assign(units.map(func(u): return u.get_path()))
	return paths

func _head_to_head() -> Dictionary:
	return {1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)}

func _archon() -> Dictionary:
	return {1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 0, 0)}

# --- Setup from the lobby ------------------------------------------------------

func test_player_nodes_are_named_by_network_id():
	_game = await _start_test_game_with_players(_head_to_head())
	assert_not_null(_game.get_node_or_null("Player_1"))
	assert_not_null(_game.get_node_or_null("Player_2"))

func test_only_network_id_1_is_local():
	_game = await _start_test_game_with_players(_head_to_head())
	assert_true(_player_node(1).is_local())
	assert_false(_player_node(2).is_local())

# Every peer must build the same teams, whatever order its dictionary was filled in.
func test_teams_follow_sorted_network_ids_not_insertion_order():
	var players := {}
	players[5] = _lobby_entry(5, 1, 3)   # inserted first, but sorts second
	players[1] = _lobby_entry(1, 0, 7)
	_game = await _start_test_game_with_players(players)
	assert_eq(_player_node(1).team, 0, "team value 7 -> index 0 (network id 1 sorts first)")
	assert_eq(_player_node(5).team, 1, "team value 3 -> index 1")
	assert_eq(GameManager.Teams.size(), 2)

func test_units_belong_to_their_slots_player():
	_game = await _start_test_game_with_players(_head_to_head())
	assert_eq(_game.get_node("lizardkin").unit_owner, _player_node(1))
	assert_eq(_game.get_node("Lizardkin").unit_owner, _player_node(2))

func test_remote_player_commands_only_its_own_units():
	_game = await _start_test_game_with_players(_head_to_head())
	var mine = _game.get_node("lizardkin")
	var theirs = _game.get_node("Lizardkin")
	var before: Vector2 = mine.movement_target
	_player_node(2).command_issuer.apply_command(_paths([mine, theirs]), _move(), [Vector2.ZERO, Vector2.ZERO], false)
	assert_eq(mine.movement_target, before, "player 2 can't move player 1's unit")
	assert_almost_eq(theirs.movement_target, TARGET, Vector2(0.1, 0.1))

# --- Archon -----------------------------------------------------------------------

func test_archon_partners_both_get_a_player_node_on_one_team():
	_game = await _start_test_game_with_players(_archon())
	assert_eq(_game.players.size(), 2)
	assert_eq(GameManager.Teams.size(), 1)
	assert_eq(GameManager.Teams[0].players.size(), 2, "both HUDs get score updates")

func test_archon_slot_is_owned_by_the_first_partner():
	_game = await _start_test_game_with_players(_archon())
	assert_eq(_game.player_map[0], _player_node(1))
	assert_eq(_game.get_node("lizardkin").unit_owner, _player_node(1))

func test_archon_partner_can_command_the_shared_army():
	_game = await _start_test_game_with_players(_archon())
	var unit = _game.get_node("lizardkin")
	_player_node(2).command_issuer.apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	assert_almost_eq(unit.movement_target, TARGET, Vector2(0.1, 0.1))

func test_archon_partners_have_separate_selections():
	_game = await _start_test_game_with_players(_archon())
	var unit = _game.get_node("lizardkin")
	_player_node(1).player_selection.replace_with([unit])
	assert_true(_player_node(2).player_selection.units.is_empty(), "partner's selection untouched")

# --- Peers leaving ------------------------------------------------------------------

func test_leaving_peer_units_stop():
	_game = await _start_test_game_with_players(_head_to_head())
	var unit = _game.get_node("Lizardkin")
	_player_node(2).command_issuer.apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	assert_eq(unit.state_machine.active_command_type, UnitStateMachine.Commands.MOVE, "precondition")
	_game._apply_peer_left(2)
	assert_eq(unit.state_machine.active_command_type, UnitStateMachine.Commands.NONE)

func test_leaving_peer_does_not_stop_other_players_units():
	_game = await _start_test_game_with_players(_head_to_head())
	var unit = _game.get_node("lizardkin")
	_player_node(1).command_issuer.apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	_game._apply_peer_left(2)
	assert_eq(unit.state_machine.active_command_type, UnitStateMachine.Commands.MOVE)

func test_archon_partner_leaving_keeps_the_army_going():
	_game = await _start_test_game_with_players(_archon())
	var unit = _game.get_node("lizardkin")
	_player_node(1).command_issuer.apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	_game._apply_peer_left(2)   # peer 1 (us) is still connected
	assert_eq(unit.state_machine.active_command_type, UnitStateMachine.Commands.MOVE)

# On the offline peer, network id 2 is never "connected", so when 1 leaves nobody is left.
func test_archon_slot_stops_when_no_connected_partner_remains():
	_game = await _start_test_game_with_players(_archon())
	var unit = _game.get_node("lizardkin")
	_player_node(1).command_issuer.apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	_game._apply_peer_left(1)
	assert_eq(unit.state_machine.active_command_type, UnitStateMachine.Commands.NONE)

func test_unknown_peer_leaving_changes_nothing():
	_game = await _start_test_game_with_players(_head_to_head())
	var unit = _game.get_node("lizardkin")
	_player_node(1).command_issuer.apply_command(_paths([unit]), _move(), [Vector2.ZERO], false)
	_game._apply_peer_left(999)
	assert_eq(unit.state_machine.active_command_type, UnitStateMachine.Commands.MOVE)

# Player nodes are never freed mid-match (units hold them as unit_owner).
func test_player_node_survives_its_peer_leaving():
	_game = await _start_test_game_with_players(_head_to_head())
	_game._apply_peer_left(2)
	await wait_process_frames(2)
	assert_true(is_instance_valid(_player_node(2)))
	assert_eq(_game.get_node("Lizardkin").unit_owner, _player_node(2))

func test_desync_snapshot_skips_dying_units():
	_game = await _start_test_game()
	var monitor = add_child_autofree(preload("res://src/globals/DesyncMonitor.gd").new())
	var unit = _game.get_node("lizardkin")
	assert_true(monitor._snapshot().has("lizardkin"), "precondition: alive units are in it")
	unit.health_component.value = 0
	assert_true(await wait_until(func(): return unit.is_dying(), 1.0), "precondition: dying")
	assert_false(monitor._snapshot().has("lizardkin"))
