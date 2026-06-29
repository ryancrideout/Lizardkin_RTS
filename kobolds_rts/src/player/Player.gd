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
# var command_issued: Command

# Multiplayer variables
@export var command_list: Array = []
var command_to_issue

@onready var select_draw = $SelectDraw
@onready var camera = $Camera2D
@onready var pause_menu = $CanvasLayer/PauseMenu
@onready var score_hud = $CanvasLayer/ScoreHUD

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		score_hud.set_should_be_visible(true)
	else:
		score_hud.set_should_be_visible(false)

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
		# ["left_click", event.position, Time.get_ticks_msec()]
		command_to_issue = command_list.pop_front()
		
		var position_modifier = []
		if selected.size() > 0:
			position_modifier = Utility.flock_movement(selected, position_modifier)
		
		# Depending on the command, feed certain parameters into the issue_units_command
		# issue_units_command.rpc(command_to_issue, position_modifier, is_shift)
		issue_units_command.rpc(command_to_issue.command, position_modifier, command_to_issue.is_shift)

func _unhandled_input(event: InputEvent) -> void:
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		# Left click functionality - select units if none selected.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				#_deselect_all.rpc()
				#_start_box_selection(event)
				# Deselect everything before we issue a new move order.
				if pending_command_type != Command.Type.NONE:
					var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					# command_list.append(command_issued.to_dict())
					command_list.append({"command": command_issued.to_dict(), "is_shift": false})
					## Reset pending command type for future commands
					#pending_command_type = Command.Type.NONE
				if pending_command_type == Command.Type.NONE:
					_deselect_all.rpc()
					_start_box_selection(event)
			elif is_selecting:
				_finalize_box_selection(event)
		
		# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
		if is_selecting:
			if event is InputEventMouseMotion:
				var scaled_selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
				select_draw.update_selecting_status(selection_start, scaled_selection_end, is_selecting)

		# Handle Shift Logic here. When we first press shift, collect commands.
		if selected != [] and Input.is_action_pressed("shift"):
			_read_shift_command(event)
			
		# The second half of the shift logic. When we release the shift key, send off commands.
		if selected != [] and Input.is_action_just_released("shift"):
			_queue_shift_command()
			
		# Handle non-shift commands.
		if selected != [] and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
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
	for unit in weakref_selected:
		if unit.get_ref():
			unit.get_ref().deselect()
			selected.erase(unit.get_ref())
			weakref_selected.erase(unit.get_ref())
			## Only deselect units that don't have the "Attack Move" modifier.
			#unit_command_modifier = unit.get_ref().state_machine.command_modifier
			## We're going to have to implement a "MOVE" command here as well.
			#if !(unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.ATTACK_MOVE
				#or unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.PATROL
				#or unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.AWAITING_COMMAND):
				#unit.get_ref().deselect()
				#selected.erase(unit.get_ref())
				#weakref_selected.erase(unit.get_ref())

func get_movement_group():
	return weakref_selected

# This might make more sense under the SelectDraw class
func _start_box_selection(event):
	is_selecting = true
	# Starting point of the rectangle selection
	selection_start = (((event.position - camera.midpoint) / camera.zoom) + camera.position)

# This might make more sense under the SelectDraw class
# For multiplayer, we need to do the box selection cordinates and pass them along.
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)
	
	# This is where we append the command.
	_execute_box_selection.rpc(selection_end, selection_start)

@rpc("any_peer", "call_local", "reliable")
func _execute_box_selection(rectangle_end, rectangle_start):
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
	for area in selected_areas:
		# TODO: This seems error prone. Maybe add a check to see if it has a parent first?
		if area.collider.name == "MouseDetection":
			# Select unit only if the player is a valid commander.
			if area.collider.get_parent().valid_commanders.has(player_id):
				selected.append(area.collider.get_parent())
				weakref_selected.append(weakref(area.collider.get_parent()))

	# Once we've selected the units, go through and let them "know" they're selected.
	for unit in selected:
		if unit != null:
			unit.select()
			unit.active_commander = self

func _read_shift_command(event):
	if event is InputEventKey:
		match event.keycode:
			KEY_A:
				pending_command_type = Command.Type.ATTACK_MOVE
				#command_name_list.append("attack_move")
				#command_position_list.append(null)
			KEY_P:
				pending_command_type = Command.Type.PATROL
				#command_name_list.append("patrol")
				#command_position_list.append(null)
			KEY_H:
				pending_command_type = Command.Type.NONE
				command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
				shift_command_queue.append(command_issued.to_dict())
				#command_name_list.append("hold")
				#command_position_list.append(null)
			KEY_S:
				pending_command_type = Command.Type.NONE
				command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
				shift_command_queue.append(command_issued.to_dict())
				#command_name_list.append("stop")
				#command_position_list.append(null)
	elif event is InputEventMouseButton:
		# If we're working with shift commands, we draw lines from the units to where the commands
		# are going. TODO: Put this in a separate function at some point.
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
		if previous_mouse_location == null:
			for unit in selected:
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
				#command_name_list.append("left_click")
				#command_position_list.append(event_position)
				previous_mouse_location = event_position
			MOUSE_BUTTON_RIGHT:
				if pending_command_type == Command.Type.NONE:
					pending_command_type = Command.Type.MOVE
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				#command_issued = Command.new(
					#pending_command_type if not Command.Type.NONE else Command.Type.MOVE, 
					#event_position, 
					#Time.get_ticks_msec())
				# Reset pending command type for future commands
				pending_command_type = Command.Type.NONE
				shift_command_queue.append(command_issued.to_dict())
				#command_name_list.append("right_click")
				#command_position_list.append(event_position)
				previous_mouse_location = event_position

func _queue_shift_command():
	# Clear the canvas of the shift lines, and clean up previous variables.
	previous_mouse_location = null
	select_draw.clear_canvas()
	# command_issued = [command_name_list.duplicate(), command_position_list.duplicate(), Time.get_ticks_msec()]
	#command_issued = {
		#"command": shift_command_queue,
		#"is_shift": true
		## "timestamp": Time.get_ticks_msec()
	#}
	# command_list.append(command_issued)
	command_list.append({"command": shift_command_queue, "is_shift": true})
	# Reset the command_name_list and command_position_list
	command_name_list.clear()
	command_position_list.clear()

func _read_and_queue_command(event):
	if event is InputEventKey:
		match event.keycode:
			KEY_A:
				pending_command_type = Command.Type.ATTACK_MOVE
				#command_issued = ["attack_move", null, Time.get_ticks_msec()]
				#command_list.append(command_issued)
			KEY_P:
				pending_command_type = Command.Type.PATROL
				#command_issued = ["patrol", null, Time.get_ticks_msec()]
				#command_list.append(command_issued)
			KEY_H:
				# Reset pending command type as "hold" applies immediately.
				pending_command_type = Command.Type.NONE
				command_issued = Command.new(Command.Type.HOLD, Vector2.ZERO, Time.get_ticks_msec())
				# command_issued = ["hold", null, Time.get_ticks_msec()]
				# command_list.append(command_issued.to_dict())
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
			KEY_S:
				# Reset pending command type as "stop" applies immediately.
				pending_command_type = Command.Type.NONE
				command_issued = Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec())
				# command_issued = ["stop", null, Time.get_ticks_msec()]
				# command_list.append(command_issued.to_dict())
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})
	elif event is InputEventMouseButton:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				# If the pending command is NONE, then no action is needed.
				if pending_command_type != Command.Type.NONE:
					command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
					# command_list.append(command_issued.to_dict())
					command_list.append({"command": command_issued.to_dict(), "is_shift": false})
					## Not 100% sure if I should reset the command here.
					#pending_command_type = Command.Type.NONE
				##command_issued = ["left_click", event_position, Time.get_ticks_msec()]
				#command_list.append(command_issued.to_dict())
			MOUSE_BUTTON_RIGHT:
				# If we don't have a pending_command_type, make it a move command.
				if pending_command_type == Command.Type.NONE:
					pending_command_type = Command.Type.MOVE
				command_issued = Command.new(pending_command_type, event_position, Time.get_ticks_msec())
				# print(Command.Type.MOVE) # This is one
				#print(pending_command_type)
				#print(command_issued.to_dict())
				# Reset pending command type for future commands
				pending_command_type = Command.Type.NONE
				#command_issued = ["right_click", event_position, Time.get_ticks_msec()]
				# command_list.append(command_issued.to_dict())
				command_list.append({"command": command_issued.to_dict(), "is_shift": false})

@rpc("any_peer", "call_local", "reliable")
func issue_units_command(issued_command, position_modifier, is_shift_command: bool = false):
	"""
	Issues commands to the unit (via Unit State Machine), but adjusts the positions of the commands
	if applicable. 
	"""
	# func issue_units_command(issued_command, position_modifier):
	var unit_index = 0
	for unit in selected:
		# Issue command here - differen logic for if we have a shift command or not.
		# print(issued_command) # { "type": 0, "position": (115.0, 156.0), "timestamp": 3405 }
		# This might not be needed?
		# var command_type = issued_command.type
		# Go through here and add the location modifier to every element in this list.
		# var command_position = issued_command.position
		# var is_shift_command = false
		# if type_string(typeof(command_type)) == "Array":
		if is_shift_command:
			# For every element in the array, add the offsets:
			#for single_position in command_position:
				#if single_position != null:
					#single_position += position_modifier[unit_index]
			for command in issued_command:
				if command.position != null:
					command.position += position_modifier[unit_index]
			
			# Make a copy of the lists so that units processing commands
			# doesn't mess the commands for other units.
			# ************************
			## Unsure if we'll need these.
			#command_type = command_type.duplicate()
			#command_position = command_position.duplicate()
			
			# New shift command, clear out the old shift command.
			#if is_instance_valid(unit):
				#unit.state_machine.command_type_list.clear()
				#unit.state_machine.command_position_list.clear()
		# Not a shift command, is a "regular command.
		else:
			if issued_command.position != null:
				issued_command.position += position_modifier[unit_index]
		if is_instance_valid(unit):
			# print(command_type) # This is an number equating to the number
			# unit.state_machine.process_command(command_type, command_position, is_shift_command)
			unit.state_machine.process_command(issued_command, is_shift_command)
		unit_index += 1
