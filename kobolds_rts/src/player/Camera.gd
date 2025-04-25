extends Camera2D

# We need a way to not have this hard coded.
#var map_width := 928
#var map_height := 512 (640)
# Note that the limit left and bottom need to be changed... dynamically.
#var map_width := 928
#var map_height := 512

var camera_width
var camera_height

var keyboard_step = 10

var mouse_start_position
var screen_start_position

var threshold = 5
var mouse_step = 5
@onready var viewport_size = get_viewport().size

var panning = false

func set_camera_parameters():
	set_width(viewport_size[0])
	set_height(viewport_size[1])
	var right_limit = GameManager.map_width
	var bottom_limit = GameManager.map_height
	set_limits(0, 0, right_limit, bottom_limit)

func _physics_process(_delta: float) -> void:
	# Move camera with WASD or Arrow Keys
	# if Input.is_action_pressed("ui_right") or Input.is_key_label_pressed(KEY_D):
	if Input.is_action_pressed("ui_right"):
		if position.x < (limit_right - camera_width / 2.0):
			position.x += keyboard_step
	# if Input.is_action_pressed("ui_left") or Input.is_key_label_pressed(KEY_A):
	if Input.is_action_pressed("ui_left"):
		if position.x > (limit_left + camera_width / 2.0):
			position.x -= keyboard_step
	# if Input.is_action_pressed("ui_up") or Input.is_key_label_pressed(KEY_W):
	if Input.is_action_pressed("ui_up"):
		if position.y > (limit_top + camera_height / 2.0):
			position.y -= keyboard_step
	# if Input.is_action_pressed("ui_down") or Input.is_key_label_pressed(KEY_S):
	if Input.is_action_pressed("ui_down"):
		if position.y < (limit_bottom - camera_height / 2.0):
			position.y += keyboard_step
	
	# Edge scrolling when the mouse gets close to the edge
	var local_mouse_position = get_viewport().get_mouse_position()
	if local_mouse_position.x < threshold:
		if position.x > (limit_left + camera_width / 2.0):
			position.x -= mouse_step
	if local_mouse_position.x > viewport_size.x - threshold:
		if position.x < (limit_right - camera_width / 2.0):
			position.x += mouse_step
	if local_mouse_position.y < threshold:
		if position.y > (limit_top + camera_height / 2.0):
			position.y -= mouse_step
	if local_mouse_position.y > viewport_size.y - threshold:
		if position.y < (limit_bottom - camera_height / 2.0):
			position.y += mouse_step
	
	# Reset the camera position if it ever goes out of bounds.
	fix_out_of_bounds_camera()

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

func fix_out_of_bounds_camera():
	# A check for, whenever the camera goes out of bounds, put it back in bounds.
	if position.x > (limit_right - camera_width / 2.0):
		position.x = (limit_right - camera_width / 2.0)
	if position.x < (limit_left + camera_width / 2.0):
		position.x = (limit_left + camera_width / 2.0)
	if position.y < (limit_top + camera_height / 2.0):
		position.y = (limit_top + camera_height / 2.0)
	if position.y > (limit_bottom - camera_height / 2.0):
		position.y = (limit_bottom - camera_height / 2.0)

func set_width(new_width: int):
	camera_width = new_width

func set_height(new_height: int):
	camera_height = new_height

# This sets the camera limits
func set_limits(new_limit_left: int, new_limit_top: int, new_limit_right: int, new_limit_bottom: int):
	limit_left = new_limit_left
	limit_top = new_limit_top
	limit_right = new_limit_right
	limit_bottom = new_limit_bottom

# TODO:
# Have UI / Menu settings for camera sensitivity.
