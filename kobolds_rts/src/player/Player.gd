extends Node2D

class_name Player

# Player ID should be a value that gets updated on initialization.
# Should also think about exporting the value.
var player_id = 0
var player_color = "orange"
var network_id = 1
var team = 0
var starting_camera_position = null

# Helper variables for Player actions
var selected = []
var weakref_selected = []
var is_selecting = false
var selection_start = Vector2.ZERO
var selection_rectangle = RectangleShape2D.new()
var previous_mouse_location = null
var control_groups: Dictionary = {}
var _last_recall_time_by_group: Dictionary = {}
const DOUBLE_TAP_WINDOW_MS := 400

# Shift-selection: whether the current box adds to the selection instead of replacing it,
# and where (in screen pixels) the press happened, to tell a click from a drag on release.
var _selection_is_append = false
var _selection_start_screen = Vector2.ZERO
const CLICK_DRAG_THRESHOLD := 4.0

# Variables for commands
var pending_command_type: Command.Type = Command.Type.NONE
var shift_command_queue: Array = []
var command_name_list = []
var command_position_list = []
var unit_command_modifier
var command_issued
var _movement_group_snapshot = null

# Multiplayer variables
@export var command_list: Array = []
var command_to_issue

@onready var select_draw = $SelectDraw
@onready var camera = $Camera2D
@onready var fog_of_war = $FogOfWar
@onready var pause_menu = $CanvasLayer/PauseMenu
@onready var score_hud = $CanvasLayer/ScoreHUD
@onready var command_card_ui = $CanvasLayer/CommandCardUI

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		score_hud.set_should_be_visible(true)
		command_card_ui.set_should_be_visible(true)
		fog_of_war.set_should_be_visible(true)
		command_card_ui.command_card.command_pressed.connect(_on_command_card_pressed)
		command_card_ui.minimap_left_clicked.connect(_on_minimap_left_clicked)
		command_card_ui.minimap_right_clicked.connect(_on_minimap_right_clicked)
		camera.make_current()
	else:
		score_hud.set_should_be_visible(false)
		command_card_ui.set_should_be_visible(false)
		fog_of_war.set_should_be_visible(false)
		# Only the local player drives a cursor.
		set_process(false)

func _process(_delta: float) -> void:
	_update_mouse_cursor()

func _update_mouse_cursor() -> void:
	# The multiplayer pause menu doesn't pause the tree, so this still runs under
	# it. Hand the cursor to the menu look instead of reacting to the world.
	if pause_menu.visible:
		Cursor.show_menu()
		return

	var mouse_screen := get_viewport().get_mouse_position()

	# Box selection, once it has moved far enough to be a drag rather than a click
	# (same threshold _finalize_box_selection() uses), so a plain click doesn't
	# flicker to the Drag cursor for a frame.
	if is_selecting and mouse_screen.distance_to(_selection_start_screen) >= CLICK_DRAG_THRESHOLD:
		Cursor.show_state(MouseCursor.State.DRAG)
		return

	# Over the command card, minimap or a menu, or while panning, nothing in the
	# world is "under" the mouse.
	var hovered_unit: Unit = null
	if get_viewport().gui_get_hovered_control() == null and not camera.panning:
		var world_position = (((mouse_screen - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		hovered_unit = _query_unit_at_point(world_position)

	var target_type := _click_target_type(pending_command_type, hovered_unit)
	var is_attack := target_type == Command.Type.ATTACK

	if pending_command_type != Command.Type.NONE:
		# Armed: flash only when the click would lock onto the hovered unit.
		# Static Target stays up over the minimap too, since a minimap click
		# with a command armed still issues it.
		if target_type != Command.Type.NONE:
			Cursor.show_state(MouseCursor.State.TARGET_FLASH, is_attack)
		else:
			Cursor.show_state(MouseCursor.State.TARGET)
	elif hovered_unit != null:
		# Nothing armed: red over anything a right-click would attack (enemies and
		# ownerless units), green over your own and allied units.
		Cursor.show_state(MouseCursor.State.HOVER, is_attack)
	else:
		Cursor.show_state(MouseCursor.State.IDLE)

func load_data(save_data: Dictionary):
	player_id = save_data.player_id
	player_color = save_data.player_color
	network_id = save_data.network_id
	team = save_data.team

	starting_camera_position = save_data.camera_position

func _physics_process(_delta) -> void:
	# Issue our commands if we have them.
	if command_list != []:
		# Command to issue structure looks like this:
		command_to_issue = command_list.pop_front()
		
		var position_modifier = []
		if selected.size() > 0:
			position_modifier = Utility.flock_movement(selected, position_modifier)
		
		# Depending on the command, feed certain parameters into the issue_units_command
		issue_units_command.rpc(command_to_issue.command, position_modifier, command_to_issue.is_shift)

func _unhandled_input(event: InputEvent) -> void:
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		# Left click functionality - start/finish a selection, or confirm an armed command.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var is_shift_held := Input.is_action_pressed("shift")
			if event.pressed:
				if pending_command_type != Command.Type.NONE:
					# Armed command. Without shift, confirm it right away. With shift, fall
					# through so _read_shift_command() below queues it as a waypoint.
					if not is_shift_held:
						var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
						_queue_command_at_world_position(event_position, MOUSE_BUTTON_LEFT)
						return
				if event.double_click:
					var world_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
					var clicked_unit := _query_unit_at_point(world_position)
					if clicked_unit != null and clicked_unit.valid_commanders.has(player_id):
						_deselect_all.rpc()
						_execute_box_selection.rpc(_find_units_of_type_on_screen(clicked_unit.scene_file_path))
						return
				else:
					# Nothing armed, so this press starts a selection. Whether it replaces the
					# current selection is decided on release (see _finalize_box_selection).
					_start_box_selection(event, is_shift_held)
					return
			elif is_selecting:
				# Finish on release whether or not shift is still held.
				_finalize_box_selection(event)
				return

		# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
		if is_selecting:
			if event is InputEventMouseMotion:
				var scaled_selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
				select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)

		# Shift+left-click directly on a unit's hitbox appends it to the current selection
		# instead of being swallowed by the shift-command dispatch below. Only applies with
		# nothing explicitly armed - matches the same precondition normal left-click
		# selection already requires (Player.gd:83 above), so an armed command's behavior
		# under shift is completely untouched. A shift+click that misses every unit (empty
		# ground, an enemy) is deliberately left alone here and falls through unchanged.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed \
				and Input.is_action_pressed("shift") and pending_command_type == Command.Type.NONE:
			var world_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
			var target_unit := _query_unit_at_point(world_position)
			if target_unit != null and target_unit.valid_commanders.has(player_id):
				_toggle_unit_in_selection.rpc(target_unit.get_path())
				return

		# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
		if is_selecting:
			if event is InputEventMouseMotion:
				var scaled_selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
				select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)

		# Handle Shift Logic here. When we first press shift, collect commands.
		if selected != [] and Input.is_action_pressed("shift"):
			_read_shift_command(event)
			
		# The second half of the shift logic. When we release the shift key, send off commands.
		elif selected != [] and Input.is_action_just_released("shift"):
			_queue_shift_command()
			
		# Handle non-shift commands.
		elif selected != [] and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
			_read_and_queue_command(event)

		if Input.is_action_just_pressed("escape"):
			pause_menu.set_camera_position(camera.get_screen_center_position())
			pause_menu.set_zoom_level(camera.zoom)
			pause_menu.handle_pause_call()

		if event is InputEventKey and event.pressed and not event.echo:
			for slot in range(0, 9):
				if event.is_action_pressed("control_group_%d" % slot):
					if Input.is_action_pressed("ctrl"):
						_assign_control_group(slot)
					else:
						_recall_control_group(slot)

@rpc("any_peer", "call_local", "reliable")
func _deselect_all():
	# Go through and deselect each item, and reset the selected array.
	for unit in weakref_selected.duplicate():
		var reference = unit.get_ref()
		if reference:
			reference.deselect()
			selected.erase(reference)
			# Disconnect the signal that emits when a unit dies; The point of that
			# signal is to remove the unit from player selection.
			if reference.state_machine.unit_died.is_connected(_on_unit_died):
				unit.get_ref().state_machine.unit_died.disconnect(_on_unit_died)
		else:
			# The unit was freed without _on_unit_died ever running for it (e.g. a
			# unit restored from a save, if that connection was ever missed again in
			# the future) - selected never got pruned for it, so do that here instead
			# of leaving a freed reference behind indefinitely.
			selected = selected.filter(func(s): return is_instance_valid(s))
		weakref_selected.erase(unit)

	# Reset pending command type for future commands
	_set_pending_command_type(Command.Type.NONE)
	
	command_card_ui.selection_panel.update_from_selection(selected)
	_movement_group_snapshot = null

func get_movement_group() -> Dictionary:
	# Built once per selection and shared by every unit given the same order.
	# Never mutated after it's built: selection changes swap in a fresh one, so
	# units already moving keep the squad they were ordered with.
	if _movement_group_snapshot == null:
		_movement_group_snapshot = {}
		for weak_unit in weakref_selected:
			var unit = weak_unit.get_ref()
			if unit:
				_movement_group_snapshot[unit.get_instance_id()] = true
	return _movement_group_snapshot

# This might make more sense under the SelectDraw class
func _start_box_selection(event, append: bool = false):
	is_selecting = true
	_selection_is_append = append
	_selection_start_screen = event.position
	# Starting point of the rectangle selection
	selection_start = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())

# This might make more sense under the SelectDraw class
# For multiplayer, we need to do the box selection cordinates and pass them along.
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)

	var is_click: bool = event.position.distance_to(_selection_start_screen) < CLICK_DRAG_THRESHOLD

	# Shift+click (barely moved): toggle the own unit under the cursor, if any.
	# Clicking empty ground or an enemy does nothing.
	if _selection_is_append and is_click:
		var target_unit := _query_unit_at_point(selection_end)
		if target_unit != null and target_unit.valid_commanders.has(player_id):
			_toggle_unit_in_selection.rpc(target_unit.get_path())
		return

	# Resolve locally on the authority only - the rectangle itself never needs to be
	# re-queried by other peers, since physics query order isn't guaranteed to match
	# across independently-simulated physics worlds.
	var unit_paths: Array[NodePath] = _query_units_in_rectangle(selection_end, selection_start)

	if not _selection_is_append:
		# Age of Empires style: a plain click always replaces the selection (so clicking
		# empty ground clears it), but a drag that catches none of your units keeps it.
		if unit_paths.is_empty() and not is_click:
			return
		_deselect_all.rpc()
	_execute_box_selection.rpc(unit_paths)
	
func _query_units_in_rectangle(rectangle_end, rectangle_start) -> Array[NodePath]:
	# Extents means distance from the middle of the rectangle.
	selection_rectangle.extents = abs(rectangle_end - rectangle_start) / 2
	# Look at our 2D world.
	var space = get_world_2d().direct_space_state
	# Query the world state about the physics we may be interested in.
	var query = PhysicsShapeQueryParameters2D.new()
	# Specifically look at the world in the area of our selection rectangle.
	query.set_shape(selection_rectangle)
	query.transform = Transform2D(0, (rectangle_end + rectangle_start) / 2)
	# Make it so we grab areas and not characters.
	query.collide_with_bodies = false
	query.collide_with_areas = true
	# Scope the query to MouseDetection's own dedicated layer (4, bit value 3) so
	# other overlapping shapes never compete for the same intersect_shape()
	# result buffer.
	query.collision_mask = 8
	# Any collision shapes in this area are "selected"
	var selected_areas := space.intersect_shape(query, 255)
	var paths: Array[NodePath] = []
	for area in selected_areas:
		if area.collider.name == "MouseDetection":
			# Select unit only if the player is a valid commander.
			if area.collider.get_parent().valid_commanders.has(player_id):
				paths.append(area.collider.get_parent().get_path())
	return paths

func _query_unit_at_point(world_position: Vector2) -> Unit:
	var space = get_world_2d().direct_space_state
	var query = PhysicsPointQueryParameters2D.new()
	query.position = world_position
	query.collide_with_bodies = false
	query.collide_with_areas = true
	query.collision_mask = 8
	var hits := space.intersect_point(query, 8)
	for hit in hits:
		if hit.collider.name == "MouseDetection":
			var unit: Unit = hit.collider.get_parent()
			# Fog of war hides enemies via 'visible', so this keeps you from clicking
			# onto units you can't see. Corpses mid-death-animation don't count either.
			if unit.visible and not unit.is_dying():
				return unit
	return null

@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(unit_paths: Array[NodePath]):
	for path in unit_paths:
		var unit = get_node_or_null(path)
		# Skip units already selected, so a shift+drag over them doesn't add duplicates.
		if unit != null and not selected.has(unit):
			selected.append(unit)
			weakref_selected.append(weakref(unit))
			if not unit.state_machine.unit_died.is_connected(_on_unit_died):
				unit.state_machine.unit_died.connect(_on_unit_died)

	# Once we've selected the units, go through and let them "know" they're selected.
	for unit in selected:
		if unit != null:
			unit.select()
			unit.active_commander = self
	command_card_ui.selection_panel.update_from_selection(selected)
	_movement_group_snapshot = null

func _on_unit_died(unit_instance):
	selected.erase(unit_instance)
	command_card_ui.selection_panel.update_from_selection(selected)
	for weak_unit in weakref_selected:
		if weak_unit.get_ref() == unit_instance:
			weakref_selected.erase(weak_unit)
			break

func _issue_move_command() -> void:
	_set_pending_command_type(Command.Type.MOVE)

func _issue_attack_move_command() -> void:
	_set_pending_command_type(Command.Type.ATTACK_MOVE)

func _issue_patrol_command() -> void:
	_set_pending_command_type(Command.Type.PATROL)

func _issue_hold_command() -> void:
	# Reset pending command type as "hold" applies immediately.
	_set_pending_command_type(Command.Type.NONE)
	command_card_ui.command_card.set_armed_command(Command.Type.HOLD)
	command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})

func _issue_stop_command() -> void:
	# Reset pending command type as "stop" applies immediately.
	_set_pending_command_type(Command.Type.NONE)
	command_card_ui.command_card.set_armed_command(Command.Type.STOP)
	command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})

func _on_command_card_pressed(command_type: Command.Type) -> void:
	match command_type:
		Command.Type.MOVE:
			_issue_move_command()
		Command.Type.ATTACK_MOVE:
			_issue_attack_move_command()
		Command.Type.PATROL:
			_issue_patrol_command()
		Command.Type.HOLD:
			_issue_hold_command()
		Command.Type.STOP:
			_issue_stop_command()

func _on_minimap_left_clicked(world_position: Vector2) -> void:
	if pending_command_type != Command.Type.NONE:
		_queue_command_at_world_position(world_position, MOUSE_BUTTON_LEFT, false, false)
	else:
		camera.position = world_position
		camera.reset_smoothing()
		camera._fix_out_of_bounds_camera()

func _on_minimap_right_clicked(world_position: Vector2) -> void:
	_queue_command_at_world_position(world_position, MOUSE_BUTTON_RIGHT, false, false)

func _read_shift_command(event):
	if event is InputEventKey:
		if event.is_action_pressed("move"):
			_issue_move_command()
		elif event.is_action_pressed("attack_move"):
			_issue_attack_move_command()
		elif event.is_action_pressed("patrol"):
			_issue_patrol_command()
		elif event.is_action_pressed("hold"):
			_set_pending_command_type(Command.Type.NONE)
			command_card_ui.command_card.set_armed_command(Command.Type.HOLD)
			command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
			shift_command_queue.append(command_issued.to_dict())
		elif event.is_action_pressed("stop"):
			_set_pending_command_type(Command.Type.NONE)
			command_card_ui.command_card.set_armed_command(Command.Type.STOP)
			command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
			shift_command_queue.append(command_issued.to_dict())
	elif event is InputEventMouseButton and event.pressed \
			and (event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT):
		# Only left/right presses can queue a command. Releases, the wheel and middle-click
		# never do, so they must not draw lines either.
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		# Remember where this segment starts before queuing, since queuing moves
		# previous_mouse_location to event_position.
		var line_start = previous_mouse_location
		if not _queue_command_at_world_position(event_position, event.button_index, true):
			return
		if line_start == null:
			for unit in selected:
				if is_instance_valid(unit):
					select_draw.queue_shift_line(unit.position, event_position)
		else:
			select_draw.queue_shift_line(line_start, event_position)
		select_draw.draw_shift_lines()

func _queue_shift_command():
	# Clear the canvas of the shift lines, and clean up previous variables.
	previous_mouse_location = null
	select_draw.clear_canvas()
	# Make a deep copy of the shift_command_queue, issue it, and then clear the shift_command_queue.
	command_list.append({"command": shift_command_queue.duplicate(true), "is_shift": true})
	shift_command_queue.clear()
	_set_pending_command_type(Command.Type.NONE)

func _read_and_queue_command(event):
	if event is InputEventKey:
		if event.is_action_pressed("move"):
			_issue_move_command()
		elif event.is_action_pressed("attack_move"):
			_issue_attack_move_command()
		elif event.is_action_pressed("patrol"):
			_issue_patrol_command()
		elif event.is_action_pressed("hold"):
			_issue_hold_command()
		elif event.is_action_pressed("stop"):
			_issue_stop_command()
	elif event is InputEventMouseButton:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		_queue_command_at_world_position(event_position, event.button_index)

func _set_pending_command_type(new_type: Command.Type) -> void:
	pending_command_type = new_type
	command_card_ui.command_card.set_armed_command(new_type)
	command_card_ui.minimap_panel.set_command_armed(new_type != Command.Type.NONE)

# Returns true if a command was actually queued. A left-click with nothing armed isn't a
# command (it's selection's job), so it returns false.
func _queue_command_at_world_position(world_position: Vector2, button_index: int, is_shift_command: bool = false, can_target_units: bool = true) -> bool:
	match button_index:
		MOUSE_BUTTON_LEFT:
			if pending_command_type == Command.Type.NONE:
				return false
			command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			# Reset pending command type for future commands
			_set_pending_command_type(Command.Type.NONE)
			return true
		MOUSE_BUTTON_RIGHT:
			command_issued = _build_click_command(pending_command_type, world_position, can_target_units)
			if is_shift_command:
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = world_position
			else:
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			# Reset pending command type for future commands
			_set_pending_command_type(Command.Type.NONE)
			return true
	return false

@rpc("any_peer", "call_local", "reliable")
func issue_units_command(issued_command, position_modifier, is_shift_command: bool = false):
	"""
	Issues commands to the unit (via Unit State Machine), but adjusts the positions of the commands
	if applicable. 
	"""
	var unit_index = 0
	for unit in selected:
		if unit_index >= position_modifier.size():
			break
		if is_shift_command:
			for command in issued_command:
				var command_copy = command.duplicate()
				if command_copy.position != Vector2.ZERO:
					command_copy.position += position_modifier[unit_index]
				if is_instance_valid(unit):
					unit.state_machine.process_command(command_copy, is_shift_command)
			
		else:
			var command_copy = issued_command.duplicate()
			if command_copy.position != Vector2.ZERO:
				command_copy.position += position_modifier[unit_index]
			if is_instance_valid(unit):
				unit.state_machine.process_command(command_copy, is_shift_command)
		unit_index += 1

# Builds the command for a click. Like StarCraft, a click that lands on a unit's
# hitbox can target that unit:
# - Attack-move: ATTACK any unit, including your own.
# - Default right-click (nothing armed): ATTACK an enemy, FOLLOW an own/allied
#   unit, otherwise it's a plain move.
# Move/Patrol ignore hitboxes. Minimap clicks pass can_target_units = false, since
# a minimap pixel covers too much ground to mean "that unit".
func _build_click_command(command_type: Command.Type, world_position: Vector2, can_target_units: bool) -> Command:
	var timestamp := Time.get_ticks_msec()
	if can_target_units:
		var target_unit := _query_unit_at_point(world_position)
		match _click_target_type(command_type, target_unit):
			Command.Type.ATTACK:
				target_unit.flash_command_target(Unit.ATTACK_FLASH_COLOR)
				return Command.new(Command.Type.ATTACK, world_position, timestamp, target_unit.get_path())
			Command.Type.FOLLOW:
				target_unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)
				return Command.new(Command.Type.FOLLOW, world_position, timestamp, target_unit.get_path())
	if command_type == Command.Type.NONE:
		command_type = Command.Type.MOVE
	return Command.new(command_type, world_position, timestamp)

# Which command a click with `command_type` armed would issue against `target_unit`:
# ATTACK, FOLLOW, or NONE if the click ignores the unit and acts on the ground.
# Shared by _build_click_command() and the mouse cursor, so the cursor never
# promises something the click won't do.
func _click_target_type(command_type: Command.Type, target_unit: Unit) -> Command.Type:
	if target_unit == null:
		return Command.Type.NONE
	# Only a default click (nothing armed) or Attack-Move can lock onto a unit;
	# Move and Patrol act on the ground under it.
	if command_type != Command.Type.ATTACK_MOVE and command_type != Command.Type.NONE:
		return Command.Type.NONE
	# "Enemy" is a team question (unit_owner.team), not valid_commanders, which is
	# about command authority. Ownerless units (e.g. a test map's units for a
	# player slot nobody filled) count as enemies, matching VisionComponent.
	var is_enemy: bool = target_unit.unit_owner == null or target_unit.unit_owner.team != team
	if command_type == Command.Type.ATTACK_MOVE or is_enemy:
		return Command.Type.ATTACK
	return Command.Type.FOLLOW

@rpc("any_peer", "call_local", "reliable")
func _toggle_unit_in_selection(unit_path: NodePath) -> void:
	var unit = get_node_or_null(unit_path)
	if unit == null or not is_instance_valid(unit):
		return
	if selected.has(unit):
		# Already selected: remove it. Same per-unit cleanup as _deselect_all().
		unit.deselect()
		selected.erase(unit)
		if unit.state_machine.unit_died.is_connected(_on_unit_died):
			unit.state_machine.unit_died.disconnect(_on_unit_died)
		for weak_unit in weakref_selected:
			if weak_unit.get_ref() == unit:
				weakref_selected.erase(weak_unit)
				break
	else:
		selected.append(unit)
		weakref_selected.append(weakref(unit))
		if not unit.state_machine.unit_died.is_connected(_on_unit_died):
			unit.state_machine.unit_died.connect(_on_unit_died)
		unit.select()
		unit.active_commander = self
	command_card_ui.selection_panel.update_from_selection(selected)
	# Selection changed, so the next order needs a fresh movement group (see get_movement_group()).
	_movement_group_snapshot = null

func _exit_tree() -> void:
	# Leaving a match (exit to menu, restart, load) mid-hover would otherwise
	# carry a red Hover or Target cursor onto the menu screen.
	Cursor.show_menu()

func _assign_control_group(slot: int) -> void:
	if selected.is_empty():
		return
	control_groups[slot] = selected.map(func(u): return weakref(u))

func _recall_control_group(slot: int) -> void:
	if not control_groups.has(slot):
		return
	var alive_units: Array = []
	for weak_unit in control_groups[slot]:
		var unit = weak_unit.get_ref()
		if is_instance_valid(unit):
			alive_units.append(unit)
	control_groups[slot] = alive_units.map(func(u): return weakref(u)) # prune while we're here
	if alive_units.is_empty():
		return

	var now := Time.get_ticks_msec()
	var is_double_tap: bool
	is_double_tap = _last_recall_time_by_group.has(slot) and (now - _last_recall_time_by_group[slot]) < DOUBLE_TAP_WINDOW_MS
	_last_recall_time_by_group[slot] = now

	# _execute_box_selection() takes a typed Array[NodePath]; map() returns an
	# untyped Array, so copy into a typed one first.
	var paths: Array[NodePath] = []
	paths.assign(alive_units.map(func(u): return u.get_path()))
	_deselect_all.rpc()
	_execute_box_selection.rpc(paths)

	if is_double_tap:
		var centroid := Vector2.ZERO
		for unit in alive_units:
			centroid += unit.position
		camera.position = centroid / alive_units.size()
		camera.reset_smoothing()

func _find_units_of_type_on_screen(unit_scene_file_path: String) -> Array[NodePath]:
	var visible_rect := Rect2(
		camera.get_screen_center_position() - Vector2(camera.width, camera.height) / 2.0,
		Vector2(camera.width, camera.height)
	)
	var paths: Array[NodePath] = []
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.scene_file_path != unit_scene_file_path:
			continue
		if not unit.valid_commanders.has(player_id):
			continue
		if visible_rect.has_point(unit.position):
			paths.append(unit.get_path())
	return paths
