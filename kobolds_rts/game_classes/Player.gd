extends Node2D

# Player ID should be a value that gets updated on initialization.
# Should also think about exporting the value.
var player_id = 0
var player_color = "orange"

# Helper variables for Player actions
var selected = []
var weakref_selected = []
var selected_areas = []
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
	# print(command_list)
	if command_list != []:
		var command_to_issue = command_list.pop_front()
		# print(command_to_issue) # This also works.
	# Note that _physics_process() runs at a fixed rate that doesn't change, we might
	# be interested in using that.
	
	# Maybe we don't do this on "process", maybe we do this on "input"
	
	# Need to issue commands to units.
	# What we need:
	# Selected Units
	# Event Position
	# Key captured
	"""
	# Maybe make this an array to make this smaller?
	# This will also have to work for deselection.
		# Maybe it's that units only get commands if selected, I think technically
		# we don't have to care if a unit is selected or not.
	var command = {
		"units": [],
		"position": [], # Could be null, could be setting the command
		"input": [], # Could be key captures
		"id": Time.get_ticks_msec(), # We need some way to identify commands, to see if they exist in the list.
	}
	"""

	# if command != null and not in commands to issue:
	# put it in list
	
	# NOTE: Make this a signal!
	# When new element enters array, do command.
	# https://forum.godotengine.org/t/how-to-create-custom-signals-for-when-variable-value-changes/5189
	# emit_signal("bleh")
	# For command in commands_to_issue:
	#	issue commands
	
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
	#
	# I think we capture the command here?
	# Only if selected != [] though.
	if selected != [] and event is not InputEventMouseMotion:
		# TODO: Translate the codes to actual inputs, maybe string inputs?
		if event is InputEventKey:
			# print(event.keycode)
			command_issued = [selected, event.keycode, null, Time.get_ticks_msec()]
			command_list.append(command_issued)
			# Send signal?
			# print(event.position) # event.position doesn't exist for keycodes.
		elif event is InputEventMouseButton:
			# print(event.button_index) # This was 1? 1 == left click, 2 == right click
			# print(event.position) # (35, 202)
			command_issued = [selected, event.button_index, event.position, Time.get_ticks_msec()]
			command_list.append(command_issued)
			# Send signal?
		# print(command_issued) # This works
	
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
