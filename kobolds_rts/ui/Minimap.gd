extends Control


signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)

@onready var redraw_timer = $RedrawTimer

var draw_rectangle: Rect2 = Rect2()
var is_dragging_camera: bool = false
var is_command_armed: bool = false
# const BLIP_RADIUS: float = 2.0
const BLIP_LENGTH: float = 2.0

func _ready() -> void:
	redraw_timer.timeout.connect(_on_redraw_timer_timeout)

# Called externally by BaseMap._initialize_player_cameras(), after
# GameManager.map_width/map_height are set — see minimap_implementation_2026-07-25.md
# Correction 2 for why this can't run from _ready() instead.
func recalculate_draw_rect() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var draw_scale = min(size.x / map_size.x, size.y / map_size.y)
	var box_size = map_size * draw_scale
	var box_origin = (size - box_size) / 2.0
	draw_rectangle = Rect2(box_origin, box_size)
	queue_redraw()

func _on_redraw_timer_timeout() -> void:
	queue_redraw()

func _draw() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		var minimap_pos = draw_rectangle.position + (unit.global_position / map_size) * draw_rectangle.size
		var blip_color: Color
		if unit.unit_owner == null:
			blip_color = Color.DIM_GRAY
		else:
			var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
			if color_option == null:
				continue
			blip_color = color_option.material.get_shader_parameter("base_color")
		var square_size = Vector2(BLIP_LENGTH * 2, BLIP_LENGTH * 2)
		# Offset the position so the square is centered on the unit coordinates
		var square_pos = minimap_pos - (square_size / 2)
		# draw_circle(minimap_pos, BLIP_LENGTH, blip_color)
		draw_rect(Rect2(square_pos, square_size), blip_color)

func _local_to_world(local_position: Vector2) -> Vector2:
	var local = local_position - draw_rectangle.position
	return (local / draw_rectangle.size) * Vector2(GameManager.map_width, GameManager.map_height)

func set_command_armed(armed: bool) -> void:
	is_command_armed = armed

#func _gui_input(event: InputEvent) -> void:
	#if event is InputEventMouseButton and event.is_pressed():
		#if not draw_rectangle.has_point(event.position):
			#return
		#if event.button_index == MOUSE_BUTTON_LEFT:
			#minimap_left_clicked.emit(_local_to_world(event.position))
		#elif event.button_index == MOUSE_BUTTON_RIGHT:
			#minimap_right_clicked.emit(_local_to_world(event.position))

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not draw_rectangle.has_point(event.position):
			return
		if event.is_pressed():
			if not is_command_armed:
				is_dragging_camera = true
			minimap_left_clicked.emit(_local_to_world(event.position))
		else:
			is_dragging_camera = false
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.is_pressed():
		if draw_rectangle.has_point(event.position):
			minimap_right_clicked.emit(_local_to_world(event.position))
	elif event is InputEventMouseMotion and is_dragging_camera:
		if draw_rectangle.has_point(event.position):
			minimap_left_clicked.emit(_local_to_world(event.position))
			# minimap_right_clicked.emit(_local_to_world(event.position))
