extends Camera2D

var map_width := 928
var map_height := 512

var camera_width := 480
var camera_height := 270

var mouse_start_position
var screen_start_position

var panning = false

func _physics_process(delta: float) -> void:
	if Input.is_action_pressed("ui_right") and position.x < (limit_right - camera_width / 2):
		position.x += 10
	if Input.is_action_pressed("ui_left") and position.x > (limit_left + camera_width / 2):
		position.x -= 10
	if Input.is_action_pressed("ui_up") and position.y > (limit_top + camera_height / 2):
		position.y -= 10
	if Input.is_action_pressed("ui_down") and position.y < (limit_bottom - camera_height / 2):
		position.y += 10
		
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
	if position.x > (limit_right - camera_width / 2):
		position.x = (limit_right - camera_width / 2)
	if position.x < (limit_left + camera_width / 2):
		position.x = (limit_left + camera_width / 2)
	if position.y < (limit_top + camera_height / 2):
		position.y = (limit_top + camera_height / 2)
	if position.y > (limit_bottom - camera_height / 2):
		position.y = (limit_bottom - camera_height / 2)
	
# TODO:
# Issue commands through camera (DONE)
# Have UI / Menu settings for camera sensitivity.
