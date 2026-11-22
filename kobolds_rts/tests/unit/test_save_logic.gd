extends GutTest

# Saves store these enums as raw ints. Inserting a value (instead of appending)
# silently corrupts every older save, so pin the current values.
func test_enums_are_append_only():
	assert_eq(Command.Type.ATTACK, 6)
	assert_eq(Command.Type.FOLLOW, 7)
	assert_eq(UnitStateMachine.Commands.ATTACK, 5)
	assert_eq(UnitStateMachine.Commands.FOLLOW, 6)
	assert_eq(UnitStateMachine.State.DYING, 4)

# Only unit-targeting commands get their target_path remapped on save/load.
func test_targets_unit():
	assert_true(Command.targets_unit(Command.Type.ATTACK))
	assert_true(Command.targets_unit(Command.Type.FOLLOW))
	assert_false(Command.targets_unit(Command.Type.MOVE))
	assert_false(Command.targets_unit(Command.Type.ATTACK_MOVE))
	assert_false(Command.targets_unit(Command.Type.PATROL))

func test_command_dict_round_trip():
	var original := Command.new(Command.Type.ATTACK, Vector2(10, 20), 1234, NodePath("/root/Game/Kobold"))
	var copy := Command.from_dict(original.to_dict())
	assert_eq(copy.type, original.type)
	assert_eq(copy.position, original.position)
	assert_eq(copy.timestamp, original.timestamp)
	assert_eq(copy.target_path, original.target_path)

func test_old_command_dict_without_target_path_still_loads():
	var copy := Command.from_dict({"type": Command.Type.MOVE, "position": Vector2.ZERO, "timestamp": 0})
	assert_eq(copy.target_path, NodePath())

func test_attack_target_survives_index_round_trip():
	# Plain nodes are enough: these helpers only use get_node_or_null()/get_path().
	var attacker = add_child_autofree(Node2D.new())
	var target = add_child_autofree(Node2D.new())
	var index_by_instance_id := {attacker.get_instance_id(): 0, target.get_instance_id(): 1}
	var command := Command.new(Command.Type.ATTACK, Vector2.ZERO, 0, target.get_path()).to_dict()

	var saved := SaveLoadManager._prepare_command_dict_for_save(command, attacker, index_by_instance_id)
	assert_false(saved.has("target_path"))
	assert_eq(saved.target_index, 1)

	var unit_parameters := {0: {"unit_object": attacker}, 1: {"unit_object": target}}
	SaveLoadManager._resolve_command_target(saved, unit_parameters)
	assert_eq(saved.target_path, target.get_path())

func test_follow_target_survives_index_round_trip():
	var follower = add_child_autofree(Node2D.new())
	var leader = add_child_autofree(Node2D.new())
	var index_by_instance_id := {follower.get_instance_id(): 0, leader.get_instance_id(): 1}
	var command := Command.new(Command.Type.FOLLOW, Vector2.ZERO, 0, leader.get_path()).to_dict()

	var saved := SaveLoadManager._prepare_command_dict_for_save(command, follower, index_by_instance_id)
	assert_false(saved.has("target_path"))
	assert_eq(saved.target_index, 1)

	var unit_parameters := {0: {"unit_object": follower}, 1: {"unit_object": leader}}
	SaveLoadManager._resolve_command_target(saved, unit_parameters)
	assert_eq(saved.target_path, leader.get_path())

func test_dead_attack_target_saves_as_minus_one():
	var attacker = add_child_autofree(Node2D.new())
	var command := Command.new(Command.Type.ATTACK, Vector2.ZERO, 0, NodePath("/root/Gone")).to_dict()
	var saved := SaveLoadManager._prepare_command_dict_for_save(command, attacker, {})
	assert_eq(saved.target_index, -1)
