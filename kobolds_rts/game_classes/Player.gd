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
		for unit in units:
			# Issue command here.
			var command_name = command_to_issue[1]
			var command_position = command_to_issue[2]
			# Maybe here we handle shift commands?
			# No, I don't think so because we need to overwrite it if we need to.
			unit.state_machine.process_command(command_name, command_position)

	# Note that _physics_process() runs at a fixed rate that doesn't change, we might
	# be interested in using that.
	
	# Maybe we don't do this on "process", maybe we do this on "input"
	
	# NOTE: Make this a signal! ...maybe?
	# When new element enters array, do command.
	# https://forum.godotengine.org/t/how-to-create-custom-signals-for-when-variable-value-changes/5189
	# emit_signal("bleh")
	
	# We might need to have a function where weakref_selected gets updated based on selection,
	# Or we need to pass that as a multiplayer variable.
	
	# Might be worth it to remember the previous 5 commands?
	pass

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
			select_draw.update_status(selection_start, (event.position + camera.position - camera_adjustment), is_selecting)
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
			select_draw.update_status(selection_start, (event.position + camera.position - camera_adjustment), is_selecting)

	#
	# Handle Shift Logic here.
	# if selected != [] and Input.is_action_just_pressed("shift"):
	if selected != [] and Input.is_action_pressed("shift"):
		# Make this a function, "handle shift pressed"
		# Also fudge I gotta draw the lines.
		# print("Shoryuken!")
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
			match event.button_index:
				MOUSE_BUTTON_LEFT:
					command_name_list.append("left_click")
					command_position_list.append(event.position)
				MOUSE_BUTTON_RIGHT:
					command_name_list.append("right_click")
					command_position_list.append(event.position)
		
	# Excellent, this works. The second half of the shift logic.
	if selected != [] and Input.is_action_just_released("shift"):
		# Make this a function, "handle shift released"
		command_issued = [selected, command_name_list.duplicate(), command_position_list.duplicate(), Time.get_ticks_msec()]
		command_list.append(command_issued)
		# Reset the command_name_list and command_position_list
		command_name_list.clear()
		command_position_list.clear()
		
	#
	# I think we capture the command here?
	# Only if selected != [] though.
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
			# Send signal?

		elif event is InputEventMouseButton:
			match event.button_index:
				MOUSE_BUTTON_LEFT:
					command_issued = [selected, "left_click", event.position, Time.get_ticks_msec()]
					command_list.append(command_issued)
				MOUSE_BUTTON_RIGHT:
					command_issued = [selected, "right_click", event.position, Time.get_ticks_msec()]
					command_list.append(command_issued)
		
			# Send signal?
		# So the trick with the shift key is:
		# It automatically starts as soon as the first command is issued.
		
		# It displays flags as a waypoint marker
		
		# Only when the commands are complete does the next one start.
		
		# In every other scenario, issuing a new command overwrites the old one.
		
		# Note that we hold down shift to issue commands, but when we release we wait 
		# For said commands to finish.
		
		# Shift should work with every other command. (Move, attack move, etc.)
		
		# I think if we press shift, then commands will have an extra field of "shift"
		# And then we have to listen for a signal for when the command is complete before
		# we release the next command.
		
		# Maybe the shift command is an array of arrays?
		
		# I think units need a current command, so then that way they can execute it
		# and if it's a shift command, then they can work on it until complete.
		
		# So we need to send signals when the command is completed.
	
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
