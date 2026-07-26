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

# Variables for commands
var pending_command_type: Command.Type = Command.Type.NONE
var shift_command_queue: Array = []
var command_name_list = []
var command_position_list = []
var unit_command_modifier
var command_issued

# Multiplayer variables
@export var command_list: Array = []
var command_to_issue

@onready var select_draw = $SelectDraw
@onready var camera = $Camera2D
@onready var pause_menu = $CanvasLayer/PauseMenu
@onready var score_hud = $CanvasLayer/ScoreHUD
@onready var command_card_ui = $CanvasLayer/CommandCardUI

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		score_hud.set_should_be_visible(true)
		command_card_ui.set_should_be_visible(true)
		command_card_ui.command_card.command_pressed.connect(_on_command_card_pressed)
		camera.make_current()
	else:
		score_hud.set_should_be_visible(false)
		command_card_ui.set_should_be_visible(false)
		
	#command_card_ui.command_card.move_pressed.connect(_issue_move_command)
	#command_card_ui.command_card.attack_move_pressed.connect(_issue_attack_move_command)
	#command_card_ui.command_card.patrol_pressed.connect(_issue_patrol_command)
	#command_card_ui.command_card.hold_pressed.connect(_issue_hold_command)
	#command_card_ui.command_card.stop_pressed.connect(_issue_stop_command)

func load_data(save_data: Dictionary):
	player_id = save_data.player_id
	player_color = save_data.player_color
	network_id = save_data.network_id
	team = save_data.team

	starting_camera_position = save_data.camera_position

func _physics_process(_delta) -> void:
	# Do we have to call these as .rpc() functions? 32:07 in the FPS video.
	# @rpc("call_local")
	# 35:14 - has @rpc("any_peer") for taking damage. Hrrm...
	# NOTE: .rpc() versus rpc_id(network_id)
	# Maybe just need to RPC the issue command command.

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
		# Left click functionality - select units if none selected.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not Input.is_action_pressed("shift"):
			if event.pressed:
				# Deselect everything before we issue a new move order.
				if pending_command_type != Command.Type.NONE:
					var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					command_list.append({"command": command_issued.to_dict(), "is_shift": false})
					# Reset pending command type for future commands
					# pending_command_type = Command.Type.NONE
					_set_pending_command_type(Command.Type.NONE)
					return
				_deselect_all.rpc()
				_start_box_selection(event)
			elif is_selecting:
				_finalize_box_selection(event)
		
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

		## This is how / where we could implement cursor animations.
		#if event is InputEventMouseButton and event.button_index == BUTTON_RIGHT:
			#$MoveAnimation.position = event.position
			#$MoveAnimation.frame = 0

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
			unit.get_ref().state_machine.unit_died.disconnect(_on_unit_died)
		weakref_selected.erase(unit)

	# Reset pending command type for future commands
	# pending_command_type = Command.Type.NONE
	_set_pending_command_type(Command.Type.NONE)
	
	command_card_ui.selection_panel.update_from_selection(selected)

func get_movement_group():
	return weakref_selected

# This might make more sense under the SelectDraw class
func _start_box_selection(event):
	is_selecting = true
	# Starting point of the rectangle selection
	selection_start = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())

# This might make more sense under the SelectDraw class
# For multiplayer, we need to do the box selection cordinates and pass them along.
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)
	
	# Resolve locally on the authority only - the rectangle itself never needs to be
	# re-queried by other peers, since physics query order isn't guaranteed to match
	# across independently-simulated physics worlds.
	var unit_paths: Array[NodePath] = _query_units_in_rectangle(selection_end, selection_start)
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
	# Any collision shapes in this area are "selected"
	var selected_areas := space.intersect_shape(query, 255)
	var paths: Array[NodePath] = []
	for area in selected_areas:
		if area.collider.name == "MouseDetection":
			# Select unit only if the player is a valid commander.
			if area.collider.get_parent().valid_commanders.has(player_id):
				paths.append(area.collider.get_parent().get_path())
	return paths

@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(unit_paths: Array[NodePath]):
	for path in unit_paths:
		var unit = get_node_or_null(path)
		if unit != null:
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

func _on_unit_died(unit_instance):
	selected.erase(unit_instance)
	command_card_ui.selection_panel.update_from_selection(selected)
	for weak_unit in weakref_selected:
		if weak_unit.get_ref() == unit_instance:
			weakref_selected.erase(weak_unit)
			break

func _issue_move_command() -> void:
	#pending_command_type = Command.Type.MOVE
	_set_pending_command_type(Command.Type.MOVE)

func _issue_attack_move_command() -> void:
	# pending_command_type = Command.Type.ATTACK_MOVE
	_set_pending_command_type(Command.Type.ATTACK_MOVE)

func _issue_patrol_command() -> void:
	# pending_command_type = Command.Type.PATROL
	_set_pending_command_type(Command.Type.PATROL)

func _issue_hold_command() -> void:
	# Reset pending command type as "hold" applies immediately.
	# pending_command_type = Command.Type.NONE
	_set_pending_command_type(Command.Type.NONE)
	command_card_ui.command_card.set_armed_command(Command.Type.HOLD)
	command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
	command_list.append({"command": command_issued.to_dict(), "is_shift": false})

func _issue_stop_command() -> void:
	# Reset pending command type as "stop" applies immediately.
	# pending_command_type = Command.Type.NONE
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

func _read_shift_command(event):
	if event is InputEventKey:
		if event.is_action_pressed("move"):
			_issue_move_command()
		elif event.is_action_pressed("attack_move"):
			_issue_attack_move_command()
		elif event.is_action_pressed("patrol"):
			_issue_patrol_command()
		elif event.is_action_pressed("hold"):
			# pending_command_type = Command.Type.NONE
			_set_pending_command_type(Command.Type.NONE)
			command_card_ui.command_card.set_armed_command(Command.Type.HOLD)
			command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
			shift_command_queue.append(command_issued.to_dict())
		elif event.is_action_pressed("stop"):
			# pending_command_type = Command.Type.NONE
			_set_pending_command_type(Command.Type.NONE)
			command_card_ui.command_card.set_armed_command(Command.Type.STOP)
			command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
			shift_command_queue.append(command_issued.to_dict())
		#match event.keycode:
			#KEY_M:
				#_issue_move_command()
			#KEY_A:
				#_issue_attack_move_command()
			#KEY_P:
				#_issue_patrol_command()
			#KEY_H:
				## pending_command_type = Command.Type.NONE
				#_set_pending_command_type(Command.Type.NONE)
				#command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
				#shift_command_queue.append(command_issued.to_dict())
			#KEY_S:
				## pending_command_type = Command.Type.NONE
				#_set_pending_command_type(Command.Type.NONE)
				#command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
				#shift_command_queue.append(command_issued.to_dict())
	elif event is InputEventMouseButton:
		# If we're working with shift commands, we draw lines from the units to where the commands
		# are going. TODO: Put this in a separate function at some point.
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		if previous_mouse_location == null:
			for unit in selected:
				#
				# TODO - We need a check to see if the unit is still valid.
				#        I ran into an error where the unit previously died.
				#
				select_draw.queue_shift_line(unit.position, event_position)
				select_draw.draw_shift_lines()
		else:
			select_draw.queue_shift_line(previous_mouse_location, event_position)
			select_draw.draw_shift_lines()
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if pending_command_type != Command.Type.NONE:
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = event_position
				# Reset pending command type for future commands
				# For shift commands specifically it MIGHT be worth it to not
				# reset the pending_command_type for ease of queuing more shift
				# commands, but then that's inconsistent behavior so I'm not sure
				# about that.
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
			MOUSE_BUTTON_RIGHT:
				if pending_command_type == Command.Type.NONE:
					# pending_command_type = Command.Type.MOVE
					_set_pending_command_type(Command.Type.MOVE)
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				# Reset pending command type for future commands
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
				shift_command_queue.append(command_issued.to_dict())
				previous_mouse_location = event_position

func _queue_shift_command():
	# Clear the canvas of the shift lines, and clean up previous variables.
	previous_mouse_location = null
	select_draw.clear_canvas()
	# Make a deep copy of the shift_command_queue, issue it, and then clear the shift_command_queue.
	command_list.append({"command": shift_command_queue.duplicate(true), "is_shift": true})
	shift_command_queue.clear()
	# pending_command_type = Command.Type.NONE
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
		#match event.keycode:
			#KEY_M:
				#_issue_move_command()
			#KEY_A:
				#_issue_attack_move_command()
			#KEY_P:
				#_issue_patrol_command()
			#KEY_H:
				#_issue_hold_command()
			#KEY_S:
				#_issue_stop_command()
	elif event is InputEventMouseButton:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.get_screen_center_position())
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				# If the pending command is NONE, then no action is needed.
				if pending_command_type != Command.Type.NONE:
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					command_list.append({"command": command_issued.to_dict(), "is_shift": false})
					# Reset pending command type for future commands
					# pending_command_type = Command.Type.NONE
					_set_pending_command_type(Command.Type.NONE)
			MOUSE_BUTTON_RIGHT:
				# If we don't have a pending_command_type, make it a move command.
				if pending_command_type == Command.Type.NONE:
					# pending_command_type = Command.Type.MOVE
					_set_pending_command_type(Command.Type.MOVE)
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				# Reset pending command type for future commands
				# pending_command_type = Command.Type.NONE
				_set_pending_command_type(Command.Type.NONE)
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})

func _set_pending_command_type(new_type: Command.Type) -> void:
	pending_command_type = new_type
	command_card_ui.command_card.set_armed_command(new_type)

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
