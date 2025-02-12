extends Node2D

var selection_start = Vector2.ZERO
var selection_end = Vector2.ZERO
var is_selecting = false

func _draw():
	if is_selecting:
		# Instead of Color.Aqua, could do Color(1, 1, 1)
		draw_rect(Rect2(selection_start, selection_end - selection_start), Color.AQUA, false)

func update_status(start: Vector2, end: Vector2, selecting: bool):
	selection_start = start
	selection_end = end
	is_selecting = selecting
	queue_redraw()
