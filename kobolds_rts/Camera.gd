extends Camera2D

var map_width := 928
var map_height := 512

var camera_width := 480
var camera_height := 270

func _physics_process(delta: float) -> void:
	if Input.is_action_pressed("ui_right") and position.x < (limit_right - camera_width / 2):
		position.x += 10
	if Input.is_action_pressed("ui_left") and position.x > (limit_left + camera_width / 2):
		position.x -= 10
	if Input.is_action_pressed("ui_up") and position.y > (limit_top + camera_height / 2):
		position.y -= 10
	if Input.is_action_pressed("ui_down") and position.y < (limit_bottom - camera_height / 2):
		position.y += 10

# TODO:
# Issue commands through camera
# Have UI / Menu settings for camera sensitivity.

#
#
#

#var selected = []
#var weakref_selected = []
#var selected_areas = []
#var is_selecting = false
#var selection_start = Vector2.ZERO
#var selection_rectangle = RectangleShape2D.new()
#
#@onready var select_draw = $"../SelectDraw"
#@onready var game = $".."
#
#var camera_adjustment = Vector2(240.0, 135.0)
#
#func _unhandled_input(event: InputEvent) -> void:
	## Left click functionality - select units if none selected.
	#if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		#if event.pressed:
			## Deselect everything before we issue a new move order.
			#_deselect_all()
			#weakref_selected = []
			#is_selecting = true
			## Starting point of the rectangle selection
			#selection_start = (event.position + position - camera_adjustment)
		#elif is_selecting:
			#is_selecting = false
			#select_draw.update_status(selection_start, (event.position + position - camera_adjustment), is_selecting)
			## Ending point of the rectangle selection
			#var selection_end = (event.position + position - camera_adjustment)
			## Extents means distance from the middle of the rectangle.
			#selection_rectangle.extents = abs(selection_end - selection_start) / 2
			## Look at our 2D world.
			#var space = game.get_world_2d().direct_space_state
			## Query the world state about the physics we may be interested in.
			#var query = PhysicsShapeQueryParameters2D.new()
			## Specifically look at the world in the area of our selection rectangle.
			#query.set_shape(selection_rectangle)
			#query.transform = Transform2D(0, (selection_end + selection_start - camera_adjustment) / 2)
			## Make it so we grab areas and not characters.
			#query.collide_with_bodies = false
			#query.collide_with_areas = true
			## Any collision shapes in this area are "selected"
			#selected_areas = space.intersect_shape(query, 255)
			#for area in selected_areas:
				## This grabs the parent of the area, which should be a unit, and then adds it.
				## TODO: This seems error prone. Maybe add a check to see if it has a parent first?
				## Only select units if they belong to the player. For now this is just "0", but this
				## will be expanded later.
				#if area.collider.name == "MouseDetection":
					#if area.collider.get_parent().unit_owner == 0:
						#selected.append(area.collider.get_parent())
						#weakref_selected.append(weakref(area.collider.get_parent()))
			## The problem the selected entities are the 2D Areas
			#for unit in selected:
				#unit.select()
	#
	## If we're in the middle of a selection, make sure our selection rectangle is updated accordingly.
	#if is_selecting:
		#if event is InputEventMouseMotion:
			#select_draw.update_status(selection_start, (event.position + position - camera_adjustment), is_selecting)
			#
	### This is how / where we could implement cursor animations.
	##if event is InputEventMouseButton and event.button_index == BUTTON_RIGHT:
		##$MoveAnimation.position = event.position
		##$MoveAnimation.frame = 0
#
#func _deselect_all():
	## Go through and deselect each item, and reset the selected array.
	#for unit in weakref_selected:
		#if unit.get_ref():
			#unit.get_ref().deselect()
	#selected = []
#
#func get_movement_group():
	#return weakref_selected
