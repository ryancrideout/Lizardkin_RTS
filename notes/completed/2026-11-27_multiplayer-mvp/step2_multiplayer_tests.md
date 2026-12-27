# Step 2: Multiplayer Tests (2026-11-27)

**Branch:** `multiplayer_menu` (Step 2). Most of these pass on the Step 1 code as-is, so you can add them before changing the lobby and they'll guard it while you work.
**Why this works without a second instance:** GUT runs on Godot's offline peer. `multiplayer.is_server()` is true, the unique id is 1, `call_local` RPCs run right away, and RPCs to remote peers go nowhere. Only the Player whose `network_id` is 1 counts as local. So everything host-side, and everything a peer does when an RPC *arrives*, can be called directly.
**Not run yet:** written against the code on 2026-11-27, but GUT can't run on the Mac checkout. Expect a typo or two on the first run.

| Section | File | Needs a code change first? |
|---|---|---|
| T1 | `tests/helpers/TestGame.gd` (helper) | No |
| T2 | `tests/unit/test_lobby.gd` | One test fails until the slot-reuse fix (T2.1) |
| T3 | `tests/integration/test_multiplayer_players.gd` | No |
| T4 | `tests/unit/test_combo.gd` (additions) | No |
| T5 | `tests/integration/test_match_controller.gd` | No |
| T6 | `tests/integration/test_net_position.gd` | No |
| T7 | `tests/unit/test_desync_monitor.gd` + one integration test | Yes, the `_diff()` split (already folded into `step2_multiplayer_menu.md` 2.7) |
| T8 | `tests/unit/test_lobby.gd` (ready check) | Yes, the `_mark_loaded()` split (T8.1) |

---

## T1. A helper for games with a hand-built lobby

In `tests/helpers/TestGame.gd`, replace `_start_test_game()` with these two functions, and add `_player_node()` after `_player()`. Existing tests keep calling `_start_test_game()` and don't change.

```gdscript
# Starts a new single-player game the same way MapSetup._on_start_button_pressed() does.
func _start_test_game() -> Node:
	return await _start_test_game_with_players({
		0: {
			"name": "Test Player",
			"id": 1,
			"player_id": 0,
			"color": PlayerColorRegistry.options[0].id,
			"team": 0,
		},
	})

# Starts a game from a hand-built lobby, the shape NetworkManager leaves in GameManager.Players
# (keyed by network id). The game type stays SINGLE_PLAYER and the peer stays offline
# (unique id 1), so nothing networked starts and only the entry with "id": 1 is local.
func _start_test_game_with_players(players: Dictionary) -> Node:
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = MAP_PATH
	GameManager.Players = players

	var game = load(MAP_PATH).instantiate()
	get_tree().root.add_child(game)       # BaseMap._ready() runs here: players, teams, owners
	get_tree().set_current_scene(game)
	# The state machine sets its starting state with call_deferred(), and vision/fog
	# set up over the first frames. Let that settle before anyone snapshots.
	await wait_physics_frames(2)
	return game

# One lobby entry, keyed by network id in GameManager.Players.
func _lobby_entry(network_id: int, player_id: int, team: int) -> Dictionary:
	return {
		"name": "Peer %d" % network_id,
		"id": network_id,
		"player_id": player_id,
		"color": PlayerColorRegistry.options[0].id,
		"team": team,
	}
```

```gdscript
# The Player node for a peer. BaseMap names them "Player_<network id>".
func _player_node(network_id: int) -> Node:
	return _game.get_node("Player_%d" % network_id)
```

On `SingleplayerTestMap`: `lizardkin` … `lizardkin5`, `Deathknight` and `LizardkinScout` are `player_id` 0. `Lizardkin` … `Lizardkin5` (capital L) are `player_id` 1, which nobody owns in single player.

---

## T2. Lobby assignment (`tests/unit/test_lobby.gd`)

```gdscript
extends GutTest

# NetworkManager's host-side lobby. On the offline peer is_server() is true, so these
# run exactly as they would on the host. sync_lobby.rpc() has no remote peers to reach.

func before_each():
	GameManager.Players = {}

func after_each():
	GameManager.Players = {}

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

# FAILS until T2.1. Slots are handed out as Players.size(), so after someone leaves,
# the next player gets a slot that's already taken.
func test_new_player_after_a_leave_gets_a_free_slot():
	NetworkManager._add_player(1, "Host", "orange")    # slot 0
	NetworkManager._add_player(200, "A", "orange")     # slot 1
	NetworkManager._add_player(300, "B", "orange")     # slot 2
	NetworkManager._on_peer_disconnected(200)           # slot 1 is free
	NetworkManager._add_player(400, "C", "orange")
	assert_ne(GameManager.Players[400].player_id, GameManager.Players[300].player_id,
		"two players must not control the same slot by accident")
	assert_eq(GameManager.Players[400].player_id, 1, "takes the lowest free slot")
```

### T2.1 The fix (real Step 2 bug)

In a lobby, someone leaving and someone else joining is normal. Today the newcomer gets `player_id = Players.size()`, which can match a player who's still there. The two would accidentally share an army, Archon-style. In `NetworkManager.gd`:

```gdscript
func _add_player(network_id: int, player_name: String, color: String) -> void:
	if GameManager.Players.has(network_id):
		return
	var slot := _lowest_free_slot()
	GameManager.Players[network_id] = {
		"name": player_name,
		"id": network_id,
		"player_id": slot,  # which units this peer controls (Archon partners share one)
		"color": color,
		"team": slot,       # Head-to-Head default: everyone on their own team
	}
	_broadcast_lobby()

# Lowest player_id nobody in the lobby has. Players.size() isn't safe once someone has left.
func _lowest_free_slot() -> int:
	var used := {}
	for info in GameManager.Players.values():
		used[info.player_id] = true
	var slot := 0
	while used.has(slot):
		slot += 1
	return slot
```

When 2.2's mode defaults land, `_add_player()` changes again (Co-Op puts everyone on team 0, Archon on slot 0). Add a test per mode then, the same shape as `test_players_get_slots_and_teams_in_join_order`.

---

## T3. Players from the lobby, Archon, and peers leaving (`tests/integration/test_multiplayer_players.gd`)

```gdscript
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
```

If `test_archon_partners_have_separate_selections` fails, check `PlayerSelection.replace_with()`'s name and whether `units` is the right field; it's taken from `TestGame._select()`.

---

## T4. Host-decided combo payout (add to `tests/unit/test_combo.gd`)

```gdscript
# 1.5: a client whose score drifted snaps to the host's total instead of adding the bonus.
func test_combo_payout_replaces_a_drifted_score():
	var score_manager = add_child_autofree(load("res://src/score_manager/ScoreManager.tscn").instantiate())
	score_manager.set_team(0)
	GameManager.Teams = {0: {"players": [], "score_manager": score_manager}}
	score_manager.score = 1500   # this peer thinks 1500; the host says 1370
	score_manager.combo = 5

	GameManager.sync_combo_payout(0, 370, 1370)

	assert_eq(score_manager.score, 1370)
	assert_eq(score_manager.combo, 0)
	assert_true(score_manager.combo_timer.is_stopped())

func test_hud_display_drops_when_the_host_total_is_lower():
	var hud = add_child_autofree(load("res://ui/ScoreHUD.tscn").instantiate())
	hud.actual_score = 1500
	hud.display_score = 1500
	hud.set_actual_score(1370)
	assert_eq(hud.actual_score, 1370)
	assert_eq(hud.display_score, 1370, "display mustn't stay above the real total")

func test_hud_display_still_counts_up_to_a_higher_total():
	var hud = add_child_autofree(load("res://ui/ScoreHUD.tscn").instantiate())
	hud.display_score = 100
	hud.set_actual_score(500)
	assert_eq(hud.display_score, 100, "counts up in _process(), doesn't jump")
```

---

## T5. Match rules (`tests/integration/test_match_controller.gd`)

```gdscript
extends "res://tests/helpers/TestGame.gd"

# MatchController._winning_team(): the default "last team with living, owned units" rule.

func _controller():
	return _game.get_node("MatchController")

func test_two_teams_alive_keeps_playing():
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	assert_eq(_controller()._winning_team(), -1)

func test_last_team_standing_wins():
	_game = await _start_test_game_with_players({1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	for unit in get_tree().get_nodes_in_group("Unit"):
		if unit.player_id == 1:
			unit.queue_free()
	await wait_process_frames(2)
	assert_eq(_controller()._winning_team(), _player_node(1).team)

func test_ownerless_units_are_not_a_team():
	_game = await _start_test_game()   # player 1's units have no owner
	assert_eq(_controller()._winning_team(), 0)
```

`test_ownerless_units_are_not_a_team` pins **today's** rule, which is also the bug in `step3_expedition_bridge_modes.md` 3.3 (Co-Op, Archon and single player "win" after one second). When Step 3 makes the rules depend on the mode, change this test to expect -1 for PvE modes, and write the Step 3 mode-rule tests first.

---

## T6. Position smoothing (`tests/integration/test_net_position.gd`)

```gdscript
extends "res://tests/helpers/TestGame.gd"

# Unit._physics_process(): the host publishes net_position; a client eases toward it,
# or snaps if it's more than NET_SNAP_DISTANCE away. Giving a unit authority 2 makes this
# (offline, id 1) peer act as a client for that unit.

func test_host_publishes_its_position():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	await wait_physics_frames(1)
	assert_eq(unit.net_position, unit.position)

func test_client_snaps_when_far_off():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	unit.set_multiplayer_authority(2)
	var host_position: Vector2 = unit.position + Vector2(Unit.NET_SNAP_DISTANCE + 36.0, 0)
	unit.net_position = host_position
	await wait_physics_frames(1)
	assert_almost_eq(unit.position, host_position, Vector2(1, 1))

func test_client_eases_when_close():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	unit.set_multiplayer_authority(2)
	var host_position: Vector2 = unit.position + Vector2(20, 0)
	unit.net_position = host_position
	await wait_physics_frames(1)
	var gap: float = unit.position.distance_to(host_position)
	assert_lt(gap, 20.0, "moved toward the host position")
	assert_gt(gap, 1.0, "didn't snap")

func test_client_ignores_net_position_until_the_host_sends_one():
	_game = await _start_test_game()
	var unit = _game.get_node("lizardkin")
	unit.set_multiplayer_authority(2)
	var start: Vector2 = unit.position
	await wait_physics_frames(2)
	assert_almost_eq(unit.position, start, Vector2(0.5, 0.5), "net_position defaults to (0,0); must not pull toward it")
```

The last one guards `_has_net_position`. Without it a client would yank every unit toward the map origin on its first tick.

---

## T7. Desync monitor

**Code change first:** the `DesyncMonitor.gd` in `step2_multiplayer_menu.md` 2.7 already has the comparison split into `_diff(host_snapshot, mine)`, so tests can call it without an RPC. Use that version.

`tests/unit/test_desync_monitor.gd`:

```gdscript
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
```

And one integration test for the dying-unit skip, appended to `tests/integration/test_multiplayer_players.gd` (it needs real units):

```gdscript
func test_desync_snapshot_skips_dying_units():
	_game = await _start_test_game()
	var monitor = add_child_autofree(preload("res://src/globals/DesyncMonitor.gd").new())
	var unit = _game.get_node("lizardkin")
	assert_true(monitor._snapshot().has("lizardkin"), "precondition: alive units are in it")
	unit.health_component.value = 0
	assert_true(await wait_until(func(): return unit.is_dying(), 1.0), "precondition: dying")
	assert_false(monitor._snapshot().has("lizardkin"))
```

(The monitor's own `_physics_process` does nothing here: there are no peers to send to.)

---

## T8. Ready check

### T8.1 The code change

Split the counting out of the RPC so a test can call it with any peer id. A direct call has no real sender id. This version also checks **which** peers reported, not just how many, so a stray or repeated report can't start the match early. In `NetworkManager.gd`, replace `_map_loaded()`:

```gdscript
# Every peer -> host (the host reaches itself through call_local).
@rpc("any_peer", "call_local", "reliable")
func _map_loaded() -> void:
	if not multiplayer.is_server():
		return
	if _mark_loaded(multiplayer.get_remote_sender_id()):
		begin_match.rpc()

# True once every player in the lobby has reported. Checks who, not how many.
func _mark_loaded(network_id: int) -> bool:
	_loaded_peers[network_id] = true
	return GameManager.Players.keys().all(func(id): return _loaded_peers.has(id))
```

Step 2's "re-check when someone disconnects while loading" (2.3) can then call the same check: after `GameManager.Players.erase(id)`, if the lobby phase is `LOADING` and `GameManager.Players.keys().all(...)` is true, `begin_match.rpc()`.

### T8.2 Tests (append to `tests/unit/test_lobby.gd`)

```gdscript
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
```

Add `NetworkManager._loaded_peers.clear()` to this file's `after_each()` too.

---

## Later: a real two-peer test in one process (stretch)

Everything above tests one side at a time. The one thing GUT can't check yet is two peers actually talking: join → `register_player` → `sync_lobby` reaching the client.

Godot can run a server and a client **in one process**: give two subtrees their own `SceneMultiplayer` with `get_tree().set_multiplayer(api, subtree_path)`, make one an ENet server on a spare port (not 8910) and the other a client to `127.0.0.1`, then `await` until the client's copy of the lobby updates. The catch: `NetworkManager` is an autoload on the default multiplayer API, so this test needs a lobby node that isn't the autoload (or `NetworkManager` logic moved into a class both can instantiate). That's a real refactor. Worth it once Step 2's lobby has settled, and it makes a great interview story ("I wrote an in-process loopback test for my netcode").

---

## Running total

About 45 new tests (T2: 8 + 3, T3: 15, T4: 3, T5: 3, T6: 4, T7: 11 + 1). On the Step 1 code, expect `test_new_player_after_a_leave_gets_a_free_slot` to fail until T2.1, and the T7/T8 tests to fail to parse until their code changes are in. Everything else should pass, and any failure there is either a typo in these notes or a real bug worth a look.
