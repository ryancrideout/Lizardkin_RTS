extends GutTest

const MAP_PATH := "res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn"
const EXPECTED_UNIT_COUNT := 12

var _game: Node = null

func before_each():
	GameManager.clear_data()
	GameManager.is_loaded_game = false
	SaveLoadManager._clear_contents_to_save()

func after_each():
	if is_instance_valid(_game):
		_game.queue_free()
	_game = null
	GameManager.clear_data()       # frees the score managers, which live under root, not the map
	get_tree().paused = false      # BaseMap._ready() pauses; make sure no test leaves it paused
	await get_tree().process_frame # let queue_free() actually happen before the next test


# ---------------------------------------------------------------------------
# Scenarios
# ---------------------------------------------------------------------------

func test_round_trip_idle_units():
	_game = await _start_test_game()

	var before := SaveLoadManager.build_save_data(_game)

	# Sanity checks on snapshot A. Without these, a bug that saves NOTHING would pass,
	# because an empty save equals an empty save.
	assert_eq(before.Units.size(), EXPECTED_UNIT_COUNT, "unit count in snapshot A")
	assert_eq(before.Players.size(), 1, "player count in snapshot A")
	# This test is about idle units. If units start fighting on their own before the
	# snapshot, the setup is wrong (not save/load), so say so clearly.
	for unit in before.Units:
		assert_eq(unit.state, UnitStateMachine.State.IDLE, "every unit should be idle in snapshot A")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)


# Example of a second scenario, to show the pattern: do something, let it run, round-trip.
func test_round_trip_mid_move():
	_game = await _start_test_game()
	var mover = _game.get_node("lizardkin")
	_issue(mover, Command.Type.MOVE, Vector2(200, 100))
	await wait_physics_frames(20)   # long enough to be moving, short enough not to arrive

	var before := SaveLoadManager.build_save_data(_game)
	var mover_index := _unit_index(_game, mover)
	assert_eq(before.Units[mover_index].state, UnitStateMachine.State.MOVING, "precondition: still moving")

	var after := await _save_load_save(before)

	SaveCompare.assert_same(self, before, after)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Starts a new single-player game the same way MapSetup._on_start_button_pressed() does.
func _start_test_game() -> Node:
	GameManager.set_game_type(GameManager.SINGLE_PLAYER)
	GameManager.is_loaded_game = false
	GameManager.current_map_scene_path = MAP_PATH
	GameManager.Players[0] = {
		"name": "Test Player",
		"id": 1,
		"player_id": 0,
		"color": PlayerColorRegistry.options[0].id,
		"team": 0,
	}

	var game = load(MAP_PATH).instantiate()
	get_tree().root.add_child(game)       # BaseMap._ready() runs here: players, teams, owners
	get_tree().set_current_scene(game)
	# The state machine sets its starting state with call_deferred(), and vision/fog
	# set up over the first frames. Let that settle before anyone snapshots.
	await wait_physics_frames(2)
	return game

# Frees the current game, loads snapshot A into a fresh game, waits for deferred setup,
# and returns snapshot B. Also points _game at the new game so after_each() frees it.
func _save_load_save(snapshot_a: Dictionary) -> Dictionary:
	_game.queue_free()
	await get_tree().process_frame
	_game = SaveLoadManager.load_from_data(snapshot_a)   # deep-copies internally (Step 0 #3)
	await wait_physics_frames(2)                          # load_state is applied via call_deferred
	return SaveLoadManager.build_save_data(_game)

# Issues a command the same way Player does: a Command turned into a Dictionary,
# handed to the unit's state machine.
func _issue(unit: Node, type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path)
	unit.state_machine.process_command(command.to_dict(), shift)

# The unit's index in the save's Units list (build_save_data() walks the game's children in order).
func _unit_index(game: Node, unit: Node) -> int:
	return game.get_children().filter(func(c): return c.is_in_group("Unit")).find(unit)
