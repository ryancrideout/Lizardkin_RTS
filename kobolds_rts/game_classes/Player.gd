extends Node2D

class_name Player

# Player ID should be a value that gets updated on initialization.
# Should also think about exporting the value.
var player_id = 0
var player_color = "orange"
var network_id = 1

# Helper variables for Player actions
var selected = []
var weakref_selected = []
var selected_areas = []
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
@export var selection_rectangle_coordinates_list = []
@export var deselect_queue = []
var command_to_issue
var selection_rectangle_coordinates
var deselect_queue_value
var ticks = 0

@onready var select_draw = $SelectDraw
@onready var camera = $Camera2D

var camera_adjustment = Vector2(240.0, 135.0)

func _ready():
	$MultiplayerSynchronizer.set_multiplayer_authority(network_id)

func _physics_process(_delta) -> void:
	# Do we have to make this client authority? We'll see.
	# Maybe we do an action manager or something? I think that kind of reorganization
	# can come after? Hmmm...
	
	# Do we have to call these as .rpc() functions? 32:07 in the FPS video.
	# @rpc("call_local")
	# 35:14 - has @rpc("any_peer") for taking damage. Hrrm...
	# NOTE: .rpc() versus rpc_id(network_id)
	# Maybe just need to RPC the issue command command.
	
	ticks += 1
	# This cleans up commands after X amount of ticks, and this is for Multiplayer
	# Specifically.
	if ticks >= 6:
		if command_list != []:
			if command_list.front() == command_to_issue:
				command_list.pop_front()
		if selection_rectangle_coordinates_list != []:
			if selection_rectangle_coordinates_list.front() == selection_rectangle_coordinates:
				selection_rectangle_coordinates_list.pop_front()
		if deselect_queue != []:
			if deselect_queue.front() == deselect_queue_value:
				deselect_queue.pop_front()
		ticks = 0

	# Issue our commands if we have them.
	if command_list != []:
		# Command to issue structure looks like this:
		# [selected, "left_click", event.position, Time.get_ticks_msec()]
		# var command_to_issue = command_list.pop_front()
		
		# May need to have logic to handle multiple commands in the command list.
		if command_list.front() != command_to_issue:
			command_to_issue = command_list.front()
			ticks = 0
			var _units = command_to_issue[0]
			
			# NOTE - can we modify this so we only do these calculations when we
			# select units? No I think we might need it here for the sake of networking.
			var position_modifier = []
			# units -> selected -> weakref_selected
			if selected.size() > 0:
				position_modifier = flock_movement(selected, position_modifier)
			
			issue_units_command.rpc(selected, command_to_issue, position_modifier)
		
	if selection_rectangle_coordinates_list != []:
		# var coordinates = selection_rectangle_coordinates_list.pop_front()
		
		# May need to have logic to handle multiple commands in the command list.
		if selection_rectangle_coordinates_list.front() != selection_rectangle_coordinates:
			selection_rectangle_coordinates = selection_rectangle_coordinates_list.front()
			ticks = 0
			
			var rectangle_end = selection_rectangle_coordinates[0]
			var rectangle_start = selection_rectangle_coordinates[1]
			execute_box_selection.rpc(rectangle_end, rectangle_start)
		
	if deselect_queue != []:
		# deselect_queue.pop_front()
		
		# May need to have logic to handle multiple commands in the command list.
		if deselect_queue.front() != deselect_queue_value:
			deselect_queue_value = deselect_queue.front()
			ticks = 0
			deselect_all.rpc()


func _unhandled_input(event: InputEvent) -> void:
	if $MultiplayerSynchronizer.get_multiplayer_authority() == multiplayer.get_unique_id():
		# Left click functionality - select units if none selected.
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				# Deselect everything before we issue a new move order.
				# We do need to do a multiplayer signal for this as well, otherwise
				# everything will be selected forever.
				# _deselect_all()
				deselect_queue.append(Time.get_ticks_msec())
				_start_box_selection(event)
			elif is_selecting:
				_finalize_box_selection(event)
		
		# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
		if is_selecting:
			if event is InputEventMouseMotion:
				select_draw.update_selecting_status(selection_start, (event.position + camera.position - camera_adjustment), is_selecting)

		# Handle Shift Logic here. When we first press shift, collect commands.
		if selected != [] and Input.is_action_pressed("shift"):
			_read_shift_command(event)
			
		# The second half of the shift logic. When we release the shift key, send off commands.
		if selected != [] and Input.is_action_just_released("shift"):
			_queue_shift_command()
			
		# Handle non-shift commands.
		if selected != [] and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
			_read_and_queue_command(event)

		## This is how / where we could implement cursor animations.
		#if event is InputEventMouseButton and event.button_index == BUTTON_RIGHT:
			#$MoveAnimation.position = event.position
			#$MoveAnimation.frame = 0

@rpc("any_peer", "call_local", "reliable")
func deselect_all():
	# Go through and deselect each item, and reset the selected array.
	for unit in weakref_selected:
		if unit.get_ref():
			# Only deselect units that don't have the "Attack Move" modifier.
			unit_command_modifier = unit.get_ref().state_machine.command_modifier
			if !(unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.ATTACK_MOVE
				or unit_command_modifier == unit.get_ref().state_machine.CommandModifiers.AWAITING_COMMAND):
				unit.get_ref().deselect()
				selected.erase(unit.get_ref())
				weakref_selected.erase(unit.get_ref())

func get_movement_group():
	return weakref_selected

func flock_movement(units, position_modifier):
	# TODO: We may need to sort this based on unit size.
	# Caution! This assumes all unit collision boxes are circles.
	var unit_radius = 0
	for unit in units:
		# This might techincally break if all of the units die during selection.
		if is_instance_valid(unit):
			# Invalid access to property or key 'collision_shape' on a base object of type
			# 'EncodedObjectAsID'
			# https://docs.godotengine.org/en/stable/classes/class_encodedobjectasid.html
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
	selection_start = (event.position + camera.position - camera_adjustment)

# This might make more sense under the SelectDraw class
# For multiplayer, we need to do the box selection cordinates and pass them along.
func _finalize_box_selection(event):
	is_selecting = false
	# Ending point of the rectangle selection
	var selection_end = (event.position + camera.position - camera_adjustment)
	select_draw.update_selecting_status(selection_start, selection_end, is_selecting)
	
	# This is where we append the command.
	selection_rectangle_coordinates_list.append([selection_end, selection_start])

@rpc("any_peer", "call_local", "reliable")
func execute_box_selection(rectangle_end, rectangle_start):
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
	selected_areas = space.intersect_shape(query, 255)
	for area in selected_areas:
		# This grabs the parent of the area, which should be a unit, and then adds it.
		# TODO: This seems error prone. Maybe add a check to see if it has a parent first?
		# Only select units if they belong to the player. For now this is just "0", but this
		# will be expanded later.
		if area.collider.name == "MouseDetection":
			# Could change this to be a check to see if it matches Player ID. 
			# Will think on this.
			# Oh we're initializing both players at once and am controlling both of
			# them. Ooooooooooh. That's a solve for Multiplayer thing.
			if area.collider.get_parent().valid_commanders.has(player_id):
				selected.append(area.collider.get_parent())
				weakref_selected.append(weakref(area.collider.get_parent()))
	# The problem the selected entities are the 2D Areas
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
		# Do we draw lines here based on event.position?
		# Need to do a for loop of the units, and then the previous command.
		var event_position = (event.position + camera.position - camera_adjustment)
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
	command_issued = [selected, command_name_list.duplicate(), command_position_list.duplicate(), Time.get_ticks_msec()]
	command_list.append(command_issued)
	# Reset the command_name_list and command_position_list
	command_name_list.clear()
	command_position_list.clear()

func _read_and_queue_command(event):
	if event is InputEventKey:
		match event.keycode:
			KEY_A:
				command_issued = [selected, "attack_move", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
			KEY_P:
				command_issued = [selected, "patrol", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
			KEY_H:
				command_issued = [selected, "hold", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
			KEY_S:
				command_issued = [selected, "stop", null, Time.get_ticks_msec()]
				command_list.append(command_issued)
	elif event is InputEventMouseButton:
		var event_position = (event.position + camera.position - camera_adjustment)
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				command_issued = [selected, "left_click", event_position, Time.get_ticks_msec()]
				command_list.append(command_issued)
			MOUSE_BUTTON_RIGHT:
				command_issued = [selected, "right_click", event_position, Time.get_ticks_msec()]
				command_list.append(command_issued)

@rpc("any_peer", "call_local", "reliable")
func issue_units_command(_units, command_to_issue_array, position_modifier):
	var unit_index = 0
	for unit in selected:
		# Issue command here.
		var command_name = command_to_issue_array[1]
		# Go through here and add the location modifier to every element in this list.
		var command_position = command_to_issue_array[2]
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
