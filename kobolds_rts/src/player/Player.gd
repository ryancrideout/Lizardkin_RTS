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
var command_name_list = []
var command_position_list = []
var is_selecting = false
var selection_start = Vector2.ZERO
var selection_rectangle = RectangleShape2D.new()

# This could maybe be changed later, it really isn't a player variable.
var unit_command_modifier
var command_issued
var previous_mouse_location = null

# Multiplayer variables
@export var command_list = []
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
			position_modifier = _flock_movement(selected, position_modifier)
		
		issue_units_command.rpc(command_to_issue, position_modifier)

func _unhandled_input(event: InputEvent) -> void:
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		# Left click functionality - select units if none selected.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				# Deselect everything before we issue a new move order.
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
			# Set the camera position so the options menu can be synced up correctly.
			# I think what we should do is - force the position to be 0,0, disable camera movement,
			# and then return the camera position to where it was, like the zoom thing.
			# pause_menu.set_camera_position(camera.get_screen_center_position() - camera.midpoint)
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
			# Only deselect units that don't have the "Attack Move" modifier.
			unit_command_modifier = unit.get_ref().state_machine.command_modifier
			# We're going to have to implement a "MOVE" command here as well.
			if !(unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.ATTACK_MOVE
				or unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.PATROL
				or unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.AWAITING_COMMAND):
				unit.get_ref().deselect()
				selected.erase(unit.get_ref())
				weakref_selected.erase(unit.get_ref())

func get_movement_group():
	return weakref_selected

func _flock_movement(units, position_modifier):
	# TODO: We may need to sort this based on unit size.
	# Caution! This assumes all unit collision boxes are circles.
	var unit_radius = 0
	for unit in units:
		# This might techincally break if all of the units die during selection.
		if is_instance_valid(unit):
			unit_radius = unit.collision_shape.shape.get_radius()
			break

	var movement_target_offset = unit_radius * 2
	# This will have to increase as we add more units.
	var depth_layer = 1
			
	# First unit will always have original coordinates
	position_modifier.append(Vector2.ZERO)
			
	# Start working on the next units in the set.
	var x_offset = 1
	var y_offset = 0
	for unit in units:
		# First we add the new position offset
		var position_offset = Vector2.ZERO
		position_offset.x += (x_offset * movement_target_offset)
		position_offset.y += (y_offset * movement_target_offset)
		position_modifier.append(position_offset)
		# Then we do the logic to determine the next offset.
				
		# NOTE: If the y_offset is less than the depth layer,
		#       Then we only need to do the X values on the edges.
		#       If the y_offset is equal to the depth layer, then
		#       we need to do the entire top and bottom row.
				
		if abs(y_offset) < depth_layer:
			# If positive, then always do negative next.
			if x_offset > 0:
				x_offset *= -1
			elif x_offset < 0:
				# Make the x_offset positive again.
				x_offset *= -1
				# Move up or down a y-layer as appropriate. 
				if y_offset == 0:
					y_offset += 1
					# Check to see if we go to the top layer next
					if y_offset == depth_layer:
						x_offset = 0
				elif y_offset > 0:
					y_offset *= -1
				elif y_offset < 0:
					y_offset *= -1
					y_offset += 1
					# If we're going to the top layer next, set
					# x_offset to be zero to help with future logic.
					if y_offset == depth_layer:
						x_offset = 0
		# Now we work on the top/bottom layer.
		elif abs(y_offset) == depth_layer:
			# Check to see if we're putting in the cordinate at the last position.
			if x_offset != (-1 * depth_layer):
				if x_offset == 0:
					x_offset += 1
				elif x_offset > 0:
					x_offset *= -1
				elif x_offset < 0:
					x_offset *= -1
					x_offset += 1
			elif x_offset == (-1 * depth_layer):
				# If we're at the top layer, go to the bottom layer
				if y_offset > 0:
					x_offset = 0
					y_offset *= -1
				elif y_offset < 0:
					# Increase the depth layer
					depth_layer += 1
					y_offset = 0
					x_offset = depth_layer
					
	return position_modifier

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
				command_name_list.append("attack_move")
				command_position_list.append(null)
			KEY_P:
				command_name_list.append("patrol")
				command_position_list.append(null)
			KEY_H:
				command_name_list.append("hold")
				command_position_list.append(null)
			KEY_S:
				command_name_list.append("stop")
				command_position_list.append(null)
	elif event is InputEventMouseButton:
		# If we're working with shift commands, we draw lines from the units to where the commands
		# are going.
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
				command_name_list.append("left_click")
				command_position_list.append(event_position)
				previous_mouse_location = event_position
			MOUSE_BUTTON_RIGHT:
				command_name_list.append("right_click")
				command_position_list.append(event_position)
				previous_mouse_location = event_position

func _queue_shift_command():
	# Clear the canvas of the shift lines, and clean up previous variables.
	previous_mouse_location = null
	select_draw.clear_canvas()
	command_issued = [command_name_list.duplicate(), command_position_list.duplicate(), Time.get_ticks_msec()]
	command_list.append(command_issued)
	# Reset the command_name_list and command_position_list
	command_name_list.clear()
	command_position_list.clear()

func _read_and_queue_command(event):
	if event is InputEventKey:
		match event.keycode:
			KEY_A:
				command_issued = ["attack_move", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
			KEY_P:
				command_issued = ["patrol", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
			KEY_H:
				command_issued = ["hold", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
			KEY_S:
				command_issued = ["stop", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
	elif event is InputEventMouseButton:
		var event_position = (((event.position - camera.midpoint) / camera.zoom) + camera.position)
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				command_issued = ["left_click", event_position, Time.get_ticks_msec()]
				command_list.append(command_issued)
			MOUSE_BUTTON_RIGHT:
				command_issued = ["right_click", event_position, Time.get_ticks_msec()]
				command_list.append(command_issued)

@rpc("any_peer", "call_local", "reliable")
func issue_units_command(command_to_issue_array, position_modifier):
	var unit_index = 0
	for unit in selected:
		# Issue command here.
		var command_name = command_to_issue_array[0]
		# Go through here and add the location modifier to every element in this list.
		var command_position = command_to_issue_array[1]
		var is_shift_command = false
		if type_string(typeof(command_name)) == "Array":
			is_shift_command = true
			# For every element in the array, add the offsets:
			for single_position in command_position:
				if single_position != null:
					single_position += position_modifier[unit_index]
			
			# Make a copy of the lists so that units processing commands
			# doesn't mess the commands for other units.
			command_name = command_name.duplicate()
			command_position = command_position.duplicate()
			
			# New shift command, clear out the old shift command.
			if is_instance_valid(unit):
				unit.state_machine.command_name_list.clear()
				unit.state_machine.command_position_list.clear()
		else:
			if command_position != null:
				command_position += position_modifier[unit_index]
		if is_instance_valid(unit):
			unit.state_machine.process_command(command_name, command_position, is_shift_command)
		unit_index += 1
