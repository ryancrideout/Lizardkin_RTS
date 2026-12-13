@tool
extends Node2D

class_name StartLocation

@export var slot: int = 0:
	set(value):
		slot = value
		queue_redraw()
		
@export var starting_force: StartingForce = null:
	set(value):
		starting_force = value
		queue_redraw()

@export var columns: int = 4:
	set(value):
		columns = max(1, value) # Prevent division by zero
		queue_redraw()

@export var spacing: Vector2 = Vector2(24, 24):
	set(value):
		spacing = value
		queue_redraw()

func build_units() -> Array:
	if starting_force == null: return []
	var total := 0
	for unit_type in starting_force.units:
		total += starting_force.units[unit_type]
	if total == 0: 
		return []

	var cols = min(columns, total)
	var rows = ceil(total / cols)
	# Center the grid on the start location, so the circle you see in the editor
	# is the middle of the army, and the camera (which centers on its position) frames it.
	var origin := position - Vector2(cols - 1, rows - 1) * spacing / 2

	var result = []
	var i = 0
	# for scene in starting_force.units (in order):
	for scene in starting_force.units:
		for n in starting_force.units[scene]:
			var unit = scene.instantiate()
			unit.name = "Slot%d_%s_%d" % [slot, unit.name, n]   # unit.name is the scene root's name, e.g. "Lizardkin"
			unit.player_id = slot
			unit.position = origin + Vector2(i % cols, i / cols) * spacing   # integer division, as in UnitSpawner
			result.append(unit)
			i += 1
			
	return result

func _draw() -> void:
	# Only draw the helper visuals inside the Godot editor
	if not Engine.is_editor_hint():
		return

	# 1. Draw the StarCraft-style start location circle at the node's center
	draw_arc(Vector2.ZERO, 24.0, 0.0, TAU, 32, Color.WHITE, 2.0)

	# 2. Draw the slot number near the center
	var font := ThemeDB.fallback_font
	var font_size := 16
	var label := str(slot)
	# Offset slightly so the text sits cleanly in the middle of the circle
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	draw_string(font, Vector2(-text_size.x / 2.0, text_size.y / 4.0), label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)

	# 3. Draw a small dot for every unit grid position
	var total := 0
	for unit_type in starting_force.units:
		total += starting_force.units[unit_type]
	if total == 0:
		return

	var cols: int = min(columns, total)
	var rows: int = ceili(float(total) / cols)
	
	# Use Vector2.ZERO instead of `position` because _draw() uses local coordinates
	var grid_origin := Vector2.ZERO - Vector2(cols - 1, rows - 1) * spacing / 2.0

	for i in range(total):
		@warning_ignore("integer_division")
		var cell := Vector2(i % cols, i / cols)
		var dot_pos := grid_origin + cell * spacing
		draw_circle(dot_pos, 4.0, Color.YELLOW)
