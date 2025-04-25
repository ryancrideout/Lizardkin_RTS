# extends Node2D
extends CanvasItem

var selection_start = Vector2.ZERO
var selection_end = Vector2.ZERO
var is_selecting = false

var straight_line_start = Vector2.ZERO
var straight_line_end = Vector2.ZERO
var draw_straight_line = false
var straight_line_coordinates = []


func _draw():
	if is_selecting:
		# Instead of Color.Aqua, could do Color(1, 1, 1)
		draw_rect(Rect2(selection_start, selection_end - selection_start), Color.AQUA, false)
	
	if draw_straight_line:
		for coordinate_pair in straight_line_coordinates:
			draw_line(coordinate_pair[0], coordinate_pair[1], Color.AQUA, 1.0)
		draw_straight_line = false
		

func update_selecting_status(start: Vector2, end: Vector2, selecting: bool):
	selection_start = start
	selection_end = end
	is_selecting = selecting
	queue_redraw()
	
func draw_shift_lines():
	draw_straight_line = true
	queue_redraw()
	
func queue_shift_line(start: Vector2, end: Vector2):
	straight_line_coordinates.append([start, end])
	
func clear_canvas():
	straight_line_coordinates.clear()
	queue_redraw()
