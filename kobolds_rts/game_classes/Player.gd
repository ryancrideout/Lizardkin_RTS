extends Node2D

# Player ID should be a value that gets updated on initialization.
# Should also think about exporting the value.
var player_id = 0
var player_color = "orange"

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
var command_list = []
var previous_mouse_location = null

@onready var select_draw = $SelectDraw
@onready var camera = $Camera2D

var camera_adjustment = Vector2(240.0, 135.0)

func _process(_some_float) -> void:
	# Issue our commands if we have them.
	if command_list != []:
		# Command to issue structure looks like this:
		# [selected, "left_click", event.position, Time.get_ticks_msec()]
		var command_to_issue = command_list.pop_front()
		var units = command_to_issue[0]
		# Okay if "units" is a size greater than one and we're doing a move command,
		# Then I think we implement the "boid" logic.
		#
		# Okay... so our options are:
		# 1) Do group movement, and then do movement in a circle for group selection.
		#    a) This might be the best way to get the most accurate movement?
		#    b) So if length of units != 1, and we have a movement command, then
		#       take the size of a unit and then extrapolate? This could get messy with 
		#       units of different sizes.
		#    c) I think this is the best approach though.
		#    d) For each unit though, take the unit size (by pixels), take the circumerence,
		#       and using that, adjust the positions. 
		#       - So if the first unit has a "size" of 128, he gets the original location.
		#       - Then the next set of positions would "rotate" around the original unit
		#         - Maybe factor in the other unit sizes as well, so that could help for the
		#           the rotation around the first big unit
		#       - Once we get a full rotation, go "further out" and then do a rotation again.
		#       - Might want to do averages for this, but this should be okay. Maybe we
		#         sort by size and go by biggest to smallest?
		# 2) Could also do it that the unit moves independently of the others (so the
		#    units in a group would have the same "move to location" coordinate), but
		#    if they detect a unit in that spot, then they stop moving.
		#       a) Problem with this is that this would be a congo line.
		
		# Implement "generate circle" logic here.
		# Please, please put this into a function later.
		var position_modifier = []
		# Don't know if we need an if statement here.
		if units.size() > 0:
			# TODO: We may need to sort this based on unit size.
			# Caution! This assumes all unit collision boxes are circles.
			var unit_radius = units[0].collision_shape.shape.get_radius()
			var movement_target_offset = unit_radius * 2
			# This will have to increase as we add more units.
			# var unit_depth = 1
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
				
				# Make this a while loop? Maybe.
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
			# print(position_modifier)
		
		var unit_index = 0
		for unit in units:
			# Issue command here.
			var command_name = command_to_issue[1]
			# Go through here and add the location modifier to every element in this list.
			var command_position = command_to_issue[2]
			# print(command_position + position_modifier[unit_index])
			var is_shift_command = false
			if type_string(typeof(command_name)) == "Array":
				is_shift_command = true
				# For every element in the array, add the offsets:
				# for position in command_position...
				#     position + position_modifier[unit_index]
				# New shift command, clear out the old shift command.
				unit.state_machine.command_name_list.clear()
				unit.state_machine.command_position_list.clear()
			else:
				command_position += position_modifier[unit_index]
			unit.state_machine.process_command(command_name, command_position, is_shift_command)
			unit_index += 1

func _unhandled_input(event: InputEvent) -> void:
	# Left click functionality - select units if none selected.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			# Deselect everything before we issue a new move order.
			_deselect_all()
			is_selecting = true
			# Starting point of the rectangle selection
			selection_start = (event.position + camera.position - camera_adjustment)
		elif is_selecting:
			is_selecting = false
			select_draw.update_selecting_status(selection_start, (event.position + camera.position - camera_adjustment), is_selecting)
			# Ending point of the rectangle selection
			var selection_end = (event.position + camera.position - camera_adjustment)
			# Extents means distance from the middle of the rectangle.
			selection_rectangle.extents = abs(selection_end - selection_start) / 2
			# Look at our 2D world.
			var space = get_world_2d().direct_space_state
			# Query the world state about the physics we may be interested in.
			var query = PhysicsShapeQueryParameters2D.new()
			# Specifically look at the world in the area of our selection rectangle.
			query.set_shape(selection_rectangle)
			query.transform = Transform2D(0, (selection_end + selection_start) / 2)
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
					if area.collider.get_parent().valid_commanders.has(player_id):
						selected.append(area.collider.get_parent())
						weakref_selected.append(weakref(area.collider.get_parent()))
			# The problem the selected entities are the 2D Areas
			for unit in selected:
				if unit != null:
					unit.select()
					unit.active_commander = self
	
	# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
	if is_selecting:
		if event is InputEventMouseMotion:
			select_draw.update_selecting_status(selection_start, (event.position + camera.position - camera_adjustment), is_selecting)

	# Handle Shift Logic here. When we first press shift, collect commands.
	if selected != [] and Input.is_action_pressed("shift"):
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
			if previous_mouse_location == null:
				for unit in selected:
					select_draw.queue_shift_line(unit.position, event.position)
					select_draw.draw_shift_lines()
			else:
				select_draw.queue_shift_line(previous_mouse_location, event.position)
				select_draw.draw_shift_lines()
			match event.button_index:
				MOUSE_BUTTON_LEFT:
					command_name_list.append("left_click")
					command_position_list.append(event.position)
					previous_mouse_location = event.position
				MOUSE_BUTTON_RIGHT:
					command_name_list.append("right_click")
					command_position_list.append(event.position)
					previous_mouse_location = event.position
		
	# The second half of the shift logic. When we release the shift key, send off commands.
	if selected != [] and Input.is_action_just_released("shift"):
		# Clear the canvas of the shift lines, and clean up previous variables.
		previous_mouse_location = null
		select_draw.clear_canvas()
		command_issued = [selected, command_name_list.duplicate(), command_position_list.duplicate(), Time.get_ticks_msec()]
		command_list.append(command_issued)
		# Reset the command_name_list and command_position_list
		command_name_list.clear()
		command_position_list.clear()
		
	# Handle non-shift commands.
	if selected != [] and event is not InputEventMouseMotion and not Input.is_action_pressed("shift"):
		# TODO: Translate the codes to actual inputs, maybe string inputs?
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
			match event.button_index:
				MOUSE_BUTTON_LEFT:
					command_issued = [selected, "left_click", event.position, Time.get_ticks_msec()]
					command_list.append(command_issued)
				MOUSE_BUTTON_RIGHT:
					command_issued = [selected, "right_click", event.position, Time.get_ticks_msec()]
					command_list.append(command_issued)
	
	## This is how / where we could implement cursor animations.
	#if event is InputEventMouseButton and event.button_index == BUTTON_RIGHT:
		#$MoveAnimation.position = event.position
		#$MoveAnimation.frame = 0

func _deselect_all():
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
	# selected = []

func get_movement_group():
	return weakref_selected
