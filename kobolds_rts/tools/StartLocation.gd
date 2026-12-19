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

# Offsets from this node for `total` units, centered on it. build_units() and _draw() both
# use this, so the editor dots are exactly where the units will spawn.
static func grid(total: int, max_columns: int, grid_spacing: Vector2) -> Array[Vector2]:
	var offsets: Array[Vector2] = []
	if total <= 0:
		return offsets
	var cols: int = mini(max_columns, total)
	var rows: int = ceili(float(total) / cols)
	var origin := -Vector2(cols - 1, rows - 1) * grid_spacing / 2.0
	for i in total:
		@warning_ignore("integer_division")
		offsets.append(origin + Vector2(i % cols, i / cols) * grid_spacing)
	return offsets

# Offsets from this node for `total` units, centered on it. build_units() and _draw() both
# use this, so the editor dots are exactly where the units will spawn.
func grid_offsets(total: int) -> Array[Vector2]:
	return grid(total, columns, spacing)

func _total_units() -> int:
	if starting_force == null:
		return 0
	var total := 0
	for scene in starting_force.units:
		total += starting_force.units[scene]
	return total

# Units not yet in the tree. BaseMap adds them (step3_start_locations.md, Part 2).
func build_units() -> Array:
	var offsets := grid_offsets(_total_units())
	var result := []
	if offsets.is_empty():
		return result
	var i := 0
	for scene in starting_force.units:   # insertion order: the same on every peer
		for n in starting_force.units[scene]:
			var unit = scene.instantiate()
			unit.name = "Slot%d_%s_%d" % [slot, unit.name, n + 1]
			unit.player_id = slot
			# Before add_child: Unit._ready() copies position into movement_target.
			unit.position = position + offsets[i]
			result.append(unit)
			i += 1
	return result

func _draw() -> void:
	if not Engine.is_editor_hint():
		return
	draw_arc(Vector2.ZERO, 24.0, 0.0, TAU, 32, Color.WHITE, 2.0)
	var font := ThemeDB.fallback_font
	var font_size := 16
	var label := str(slot)
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	draw_string(font, Vector2(-text_size.x / 2.0, text_size.y / 4.0), label,
		HORIZONTAL_ALIGNMENT_CENTER, -1, font_size, Color.WHITE)
	# _draw() is in local space, so the offsets are used as they are.
	for offset in grid_offsets(_total_units()):
		draw_circle(offset, 4.0, Color.YELLOW)
