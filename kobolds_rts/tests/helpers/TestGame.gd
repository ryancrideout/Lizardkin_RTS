class_name TestGame
extends GutTest

var _game: Node = null
const MAP_PATH := "res://maps/SingleplayerTestMap/SingleplayerTestMap.tscn"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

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

# Player 0's Player node in the current game. Works for a fresh game and a loaded one,
# since both key player_map by player_id.
func _player() -> Node:
	return _game.player_map[0]

# Selects units the way a box-drag does. The real game always selects before it commands,
# and set_movement_target() depends on that (it asks active_commander for a movement group).
func _select(units: Array) -> void:
	_player().player_selection.replace_with(units)

# Orders the current selection the same way Player does after a click. Every selected unit
# gets the same point (no formation offsets), which is all these tests need.
func _order(type: Command.Type, position: Vector2, target: Node = null, shift := false) -> void:
	var player = _player()
	var target_path := target.get_path() if target != null else NodePath()
	var command := Command.new(type, position, Time.get_ticks_msec(), target_path).to_dict()
	var units: Array = player.selection.units
	var unit_paths: Array[NodePath] = []
	unit_paths.assign(units.map(func(u): return u.get_path()))
	var offsets := []
	offsets.resize(units.size())
	offsets.fill(Vector2.ZERO)
	# The shift branch of apply_command() expects a list of commands.
	var command_to_enter
	if shift:
		command_to_enter = [command]
	else:
		command_to_enter = command
	player.command_issuer.apply_command(unit_paths, command_to_enter, offsets, shift)

# The unit's index in the save's Units list (build_save_data() walks the game's children in order).
func _unit_index(game: Node, unit: Node) -> int:
	return game.get_children().filter(func(c): return c.is_in_group("Unit")).find(unit)

# The unit at a save index (the inverse of _unit_index()).
func _unit_at(game: Node, index: int) -> Node:
	return game.get_children().filter(func(c): return c.is_in_group("Unit"))[index]
