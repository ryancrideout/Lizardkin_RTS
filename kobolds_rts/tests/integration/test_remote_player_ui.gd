extends "res://tests/helpers/TestGame.gd"

# On the host, the other player's Player node comes later in the tree, so its CanvasLayer
# sits on top. It must not swallow clicks meant for our own command card.

func test_host_can_click_its_own_minimap():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	await wait_process_frames(2)
	var minimap = _player_node(1).command_card_ui.minimap_panel
	watch_signals(minimap)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = minimap.get_global_rect().get_center()
	click.global_position = click.position
	get_tree().root.push_input(click, true)
	assert_signal_emitted(minimap, "minimap_left_clicked")

func test_only_the_local_players_ui_is_shown():
	_game = await _start_test_game_with_players(
		{1: _lobby_entry(1, 0, 0), 2: _lobby_entry(2, 1, 1)})
	assert_true(_player_node(1).get_node("CanvasLayer").visible)
	assert_false(_player_node(2).get_node("CanvasLayer").visible)
