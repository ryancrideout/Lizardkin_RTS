extends Camera2D

var width
var height
var midpoint

var mouse_start_position
var screen_start_position

var threshold = 5
var mouse_step = 5
var keyboard_step = 10
var viewport_size

var panning = false
var is_paused = false

const MOST_ZOOMED_OUT = Vector2(0.2,0.2)
const MOST_ZOOMED_IN = Vector2(6,6)
const ZOOM_SPEED = 1
var zoom_in = false
var zoom_out = false


func _ready() -> void:
	viewport_size = get_window().content_scale_size
	get_viewport().size_changed.connect(_on_viewport_size_changed)

func set_camera_parameters():
	_recalculate_view_limits()
	_set_camera_midpoint()
	if get_parent().starting_camera_position != null:
		position = get_parent().starting_camera_position

func _physics_process(_delta: float) -> void:
	if not is_paused:
		_handle_keyboard_movement()
		_handle_mouse_movement()
				
		if Input.is_action_just_released("mouse_wheel_down") and zoom > MOST_ZOOMED_OUT:
			zoom = (zoom - Vector2(0.1, 0.1)).clamp(MOST_ZOOMED_OUT, MOST_ZOOMED_IN)
			_recalculate_view_limits()

		if Input.is_action_just_released("mouse_wheel_up") and zoom < MOST_ZOOMED_IN:
			zoom = (zoom + Vector2(0.1, 0.1)).clamp(MOST_ZOOMED_OUT, MOST_ZOOMED_IN)
			_recalculate_view_limits()

		# Reset the camera position if it ever goes out of bounds.
		_fix_out_of_bounds_camera()

func _input(event):
	if event.is_action("mouse_wheel_click"):
		if event.is_pressed():
			mouse_start_position = event.position
			screen_start_position = position
			panning = true
		else:
			panning = false
	elif event is InputEventMouseMotion and panning:
		position = zoom * (mouse_start_position - event.position) + screen_start_position

func _handle_keyboard_movement() -> void:
	# Move camera with WASD or Arrow Keys
	# if Input.is_action_pressed("ui_right") or Input.is_key_label_pressed(KEY_D):
	if Input.is_action_pressed("ui_right"):
		if position.x < (limit_right - width / 2.0):
			position.x += keyboard_step * OptionsManager.scroll_rate
	# if Input.is_action_pressed("ui_left") or Input.is_key_label_pressed(KEY_A):
	if Input.is_action_pressed("ui_left"):
		if position.x > (limit_left + width / 2.0):
			position.x -= keyboard_step * OptionsManager.scroll_rate
	# if Input.is_action_pressed("ui_up") or Input.is_key_label_pressed(KEY_W):
	if Input.is_action_pressed("ui_up"):
		if position.y > (limit_top + height / 2.0):
			position.y -= keyboard_step * OptionsManager.scroll_rate
	# if Input.is_action_pressed("ui_down") or Input.is_key_label_pressed(KEY_S):
	if Input.is_action_pressed("ui_down"):
		if position.y < (limit_bottom - height / 2.0):
			position.y += keyboard_step * OptionsManager.scroll_rate

func _handle_mouse_movement() -> void:
	# Edge scrolling when the mouse gets close to the edge
	var local_mouse_position = get_viewport().get_mouse_position()
	if local_mouse_position.x < threshold:
		if position.x > (limit_left + width / 2.0):
			position.x -= mouse_step * OptionsManager.scroll_rate
	if local_mouse_position.x > viewport_size.x - threshold:
		if position.x < (limit_right - width / 2.0):
			position.x += mouse_step * OptionsManager.scroll_rate
	if local_mouse_position.y < threshold:
		if position.y > (limit_top + height / 2.0):
			position.y -= mouse_step * OptionsManager.scroll_rate
	if local_mouse_position.y > viewport_size.y - threshold:
		if position.y < (limit_bottom - height / 2.0):
			position.y += mouse_step * OptionsManager.scroll_rate

func _fix_out_of_bounds_camera():
	# Check to prevent calling this function before the camera is ready.
	if width == null or height == null:
		return
	
	var min_x = limit_left + width / 2.0
	var max_x = limit_right - width / 2.0
	print("X range: ", min_x, " to ", max_x, " (degenerate=", min_x > max_x, ")")
	if min_x > max_x:
		position.x = (limit_left + limit_right) / 2.0
	else:
		position.x = clamp(position.x, min_x, max_x)
		
	var min_y = limit_top + height / 2.0
	var max_y = limit_bottom - height / 2.0
	print("Y range: ", min_y, " to ", max_y, " (degenerate=", min_y > max_y, ")")
	if min_y > max_y:
		position.y = (limit_top + limit_bottom) / 2.0
	else:
		position.y = clamp(position.y, min_y, max_y)
	
	## A check for, whenever the camera goes out of bounds, put it back in bounds.
	#if (limit_right - width / 2.0) < (limit_left + width / 2.0):
		#position.x = (limit_left + limit_right) / 2.0
	#else:
		#if position.x > (limit_right - width / 2.0):
			#position.x = (limit_right - width / 2.0)
		#if position.x < (limit_left + width / 2.0):
			#position.x = (limit_left + width / 2.0)
	#
	#if (limit_top - height / 2.0) < (limit_bottom + height / 2.0):
		#position.y = (limit_top + limit_bottom) / 2.0
	#else:
		#if position.y < (limit_top + height / 2.0):
			#position.y = (limit_top + height / 2.0)
		#if position.y > (limit_bottom - height / 2.0):
			#position.y = (limit_bottom - height / 2.0)

func _set_width(new_width: int):
	width = new_width

func _set_height(new_height: int):
	height = new_height

func _set_camera_midpoint():
	midpoint = Vector2(width / 2.0, height / 2.0)
	
func _recalculate_view_limits() -> void:
	_set_width(viewport_size[0] / zoom[0])
	_set_height(viewport_size[1] / zoom[1])
	_set_limits(0, 0, GameManager.map_width, GameManager.map_height)

# This sets the camera limits
func _set_limits(new_limit_left: int, new_limit_top: int, new_limit_right: int, new_limit_bottom: int):
	limit_left = new_limit_left
	limit_top = new_limit_top
	limit_right = new_limit_right
	limit_bottom = new_limit_bottom

func _on_viewport_size_changed():
	viewport_size = get_window().content_scale_size
	_recalculate_view_limits()
	_fix_out_of_bounds_camera()

# TODO:
# Have UI / Menu settings for camera sensitivity.
