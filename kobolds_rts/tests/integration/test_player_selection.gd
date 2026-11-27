extends "res://tests/helpers/TestGame.gd"

# PlayerSelection: the local selection list, control groups and movement-group snapshot.

func _selection() -> PlayerSelection:
	return _player().player_selection

func test_add_toggle_clear():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")

	sel.add_many([a, b, a])
	assert_eq(sel.units.size(), 2, "no duplicates")
	assert_true(a.selected, "selection ring on")
	assert_eq(a.active_commander, _player(), "active_commander set (save/load reads it)")

	sel.toggle(a)
	assert_false(sel.has(a), "toggle removes a selected unit")
	assert_false(a.selected, "and turns its ring off")
	sel.toggle(a)
	assert_true(sel.has(a), "toggle adds an unselected unit")

	sel.clear()
	assert_true(sel.is_empty())
	assert_false(b.selected)

func test_replace_with_swaps_the_selection():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.add(a)
	sel.replace_with([b])
	assert_eq(sel.units.size(), 1)
	assert_true(sel.has(b))
	assert_false(a.selected, "old unit released")

func test_changed_signal_fires():
	_game = await _start_test_game()
	var sel := _selection()
	watch_signals(sel)
	sel.add(_game.get_node("lizardkin"))
	assert_signal_emitted(sel, "changed")

func test_dying_unit_leaves_the_selection():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.replace_with([a, b])
	a.health_component.value = 0
	assert_true(await wait_until(func(): return not sel.has(a), 1.0), "removed when it starts dying")
	assert_true(sel.has(b), "the other unit stays")

func test_recall_group_prunes_freed_units():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.replace_with([a, b])
	sel.assign_group(1)
	sel.clear()

	b.queue_free()
	await wait_process_frames(2)

	sel.recall_group(1)
	assert_eq(sel.units.size(), 1, "only the live unit comes back")
	assert_true(sel.has(a))
	assert_eq(sel.control_groups[1].size(), 1, "the group itself was pruned")

func test_recall_group_reports_double_tap():
	_game = await _start_test_game()
	var sel := _selection()
	sel.replace_with([_game.get_node("lizardkin")])
	sel.assign_group(2)
	assert_false(sel.recall_group(2), "first tap")
	assert_true(sel.recall_group(2), "second tap inside the window")

func test_recall_missing_group_keeps_selection():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	sel.replace_with([a])
	assert_false(sel.recall_group(7))
	assert_true(sel.has(a))

func test_movement_group_is_cached_until_selection_changes():
	_game = await _start_test_game()
	var sel := _selection()
	var a = _game.get_node("lizardkin")
	var b = _game.get_node("lizardkin2")
	sel.replace_with([a, b])
	var group := sel.get_movement_group()
	assert_true(group.has(a.get_instance_id()) and group.has(b.get_instance_id()))
	assert_same(sel.get_movement_group(), group, "same dictionary until the selection changes")

	sel.remove(b)
	var new_group := sel.get_movement_group()
	assert_ne(new_group, group, "a fresh one after a change")
	assert_true(group.has(b.get_instance_id()), "the old snapshot is never mutated")
	
