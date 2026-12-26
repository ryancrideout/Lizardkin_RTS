@tool
extends Node2D

class_name SpawnLocation

# A numbered point on the map. It only says *where*. What spawns here, when, and for whom
# is decided by whoever uses it (BountyDirector's waves). Waves also use these as patrol
# and attack-move destinations, so one set of points does both jobs.

## Waves refer to locations by this number. Keep it unique on the map.
@export var id: int = 0:
	set(value):
		id = value
		queue_redraw()

@export var columns: int = 4:
	set(value):
		columns = max(1, value)
		queue_redraw()

@export var spacing: Vector2 = Vector2(24, 24):
	set(value):
		spacing = value
		queue_redraw()

## Editor only: how many dots to preview. It doesn't limit anything in the game.
@export var preview_count: int = 6:
	set(value):
		preview_count = max(0, value)
		queue_redraw()

const EDITOR_COLOR := Color(0.3, 0.9, 1.0)

func _ready() -> void:
	if not Engine.is_editor_hint():
		add_to_group("SpawnLocation")

# World positions for `count` units in this location's grid.
func grid_positions(count: int) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for offset in StartLocation.grid(count, columns, spacing):
		result.append(global_position + offset)
	return result

# World positions for `count` units on a circle around this location (guards around a
# prisoner). The first one is at the right, then clockwise.
func ring_positions(count: int, radius: float) -> Array[Vector2]:
	var result: Array[Vector2] = []
	for i in count:
		result.append(global_position + Vector2.RIGHT.rotated(TAU * i / count) * radius)
	return result

func _draw() -> void:
	if not Engine.is_editor_hint():
		return
	# A square, so it can't be mistaken for a StartLocation's circle.
	draw_rect(Rect2(-12, -12, 24, 24), EDITOR_COLOR, false, 2.0)
	var font := ThemeDB.fallback_font
	var label := "S%d" % id
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, 16)
	draw_string(font, Vector2(-text_size.x / 2.0, -16.0), label,
		HORIZONTAL_ALIGNMENT_CENTER, -1, 16, EDITOR_COLOR)
	for offset in StartLocation.grid(preview_count, columns, spacing):
		draw_circle(offset, 3.0, EDITOR_COLOR)
