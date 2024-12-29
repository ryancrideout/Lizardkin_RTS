extends Node2D

var selected = []
var is_selecting = false
var selection_start = Vector2.ZERO
var selection_rectangle = RectangleShape2D.new()

@onready var select_draw = $SelectDraw

func _unhandled_input(event: InputEvent) -> void:
	# Left click functionality - select units if none selected.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			# Deselect everything before we issue a new move order.
			_deselect_all()
			is_selecting = true
			# Starting point of the rectangle selection
			selection_start = event.position
		elif is_selecting:
			is_selecting = false
			select_draw.update_status(selection_start, event.position, is_selecting)
			# Ending point of the rectangle selection
			var selection_end = event.position
			# Extents means distance from the middle of the rectangle.
			selection_rectangle.extents = (selection_end - selection_start) / 2
			# Look at our 2D world.
			var space = get_world_2d().direct_space_state
			# Query the world state about the physics we may be interested in.
			var query = PhysicsShapeQueryParameters2D.new()
			# Specifically look at the world in the area of our selection rectangle.
			query.set_shape(selection_rectangle)
			query.transform = Transform2D(0, (selection_end + selection_start) / 2)
			# Any collision shapes in this area are "selected"
			selected = space.intersect_shape(query)
			for unit in selected:
				unit.collider.select()
	
	# If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
	if is_selecting:
		if event is InputEventMouseMotion:
			select_draw.update_status(selection_start, event.position, is_selecting)
			
	# Right click functionality. For now, this is the mere move command.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			# For every selected unit, move to the position specified.
			for item in selected:
				item.collider.move_to(event.position)

#func _unhandled_input(event: InputEvent) -> void:
	#if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		#if event.pressed:
			## Deselect everything before we issue a new move order.
			#_deselect_all()
			## If we currently have nothing selected, begin selection.
			#if selected.size() == 0:
				## Start selection
				#is_selecting = true
				#selection_start = event.position
			#else:
				## For every selected unit, move to the position specified.
				#for item in selected:
					#item.collider.target = event.position
		#elif is_selecting:
			## Selection is currently in progress.
			#is_selecting = false
			#queue_redraw()
			#var selection_end = event.position
			#selection_rectangle.extents = abs(selection_end - selection_start) / 2
			#var space = get_world_2d().direct_space_state
			#var physics_shape_query = PhysicsShapeQueryParameters2D.new()
			#physics_shape_query.shape = selection_rectangle
			#physics_shape_query.collision_mask = 1
			#physics_shape_query.transform = Transform2D(0, (selection_end + selection_start) / 2)
			#selected = space.intersect_shape(physics_shape_query)
			## print(selected) # [{ "rid": RID(4247722655744), "collider_id": 29645341968, "collider": lizardkin:<CharacterBody2D#29645341968>, "shape": 0 }]
			#for item in selected:
				#item.collider.selected = true
				#
	#if event is InputEventMouseMotion and is_selecting:
		## Actively update the rectangle we're drawing while selecting.
		#queue_redraw()
#
	## For now, this is the mere move command.
	#if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		#if event.pressed:
			## For every selected unit, move to the position specified.
			#for item in selected:
				#item.collider.target = event.position
			## _deselect_all()
#
#func _draw():
	## Draw the rectangle while we're selecting.
	#if is_selecting:
		#draw_rect(Rect2(selection_start, get_global_mouse_position() - selection_start), Color.AQUA, false, 2.0)
		#
func _deselect_all():
	# Go through and deselect each item, and reset the selected array.
	for item in selected:
		item.collider.deselect()
	selected = []
