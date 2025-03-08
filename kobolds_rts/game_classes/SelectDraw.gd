# extends Node2D
extends CanvasItem

var selection_start = Vector2.ZERO
var selection_end = Vector2.ZERO
var is_selecting = false

var straight_line_start = Vector2.ZERO
var straight_line_end = Vector2.ZERO
var draw_straight_line = false

#signal draw_line_signal

func _draw():
	if is_selecting:
		# Instead of Color.Aqua, could do Color(1, 1, 1)
		draw_rect(Rect2(selection_start, selection_end - selection_start), Color.AQUA, false)
	
	if draw_straight_line:
		print("Shoryuken?")
		draw_line(straight_line_start, straight_line_end, Color.AQUA, 1.0)
		draw_straight_line = false
		
	## Signals don't seem to work.
	#if Signal(self, "draw_line_signal"):
		#draw_line(Vector2(1.5, 1.0), Vector2(1.5, 4.0), Color.AQUA, 1.0)
	# if shift_line:
	#	draw_line(Vector2(1.5, 1.0), Vector2(1.5, 4.0), Color.GREEN, 1.0)
	#	draw_multiline?

func update_selecting_status(start: Vector2, end: Vector2, selecting: bool):
	selection_start = start
	selection_end = end
	is_selecting = selecting
	queue_redraw()
	
func draw_shift_line(start: Vector2, end: Vector2):
	straight_line_start = start
	straight_line_end = end
	draw_straight_line = true
	# I think I have to queue up the drawings somehow, or make it consistent. 
	queue_redraw()
	
func clear_canvas():
	queue_redraw()

	# draw_line_signal.emit()
	# draw_line(start, end, Color.AQUA, 0.5)
	# queue_redraw()
