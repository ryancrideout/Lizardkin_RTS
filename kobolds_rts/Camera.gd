extends Camera2D

var map_width := 928
var map_height := 512

var camera_width := 480
var camera_height := 270

func _physics_process(delta: float) -> void:
	if Input.is_action_pressed("ui_right") and position.x < (limit_right - camera_width / 2):
		position.x += 10
	if Input.is_action_pressed("ui_left") and position.x > (limit_left + camera_width / 2):
		position.x -= 10
	if Input.is_action_pressed("ui_up") and position.y > (limit_top + camera_height / 2):
		position.y -= 10
	if Input.is_action_pressed("ui_down") and position.y < (limit_bottom - camera_height / 2):
		position.y += 10
