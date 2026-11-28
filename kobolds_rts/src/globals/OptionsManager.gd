extends Node

const options_save_location = "user://Options.json"

# Default values.
var scroll_rate = 1.0
var window_size: Vector2i = Vector2i(1920, 1080)
var display_mode: int = Window.MODE_FULLSCREEN
var player_name: String = "Player"
var player_color: String = ""  # PlayerColorOption id. "" = whatever the dropdown picks first.

# Preset resolutions recommendation
const RESOLUTION_PRESETS = [
	Vector2i(1280, 720),
	Vector2i(1600, 900),
	Vector2i(1920, 1080),
	Vector2i(2560, 1440)
]

func save_options():
	var options_to_save: Dictionary = {
		"scroll_rate": scroll_rate,
		"window_size": window_size,
		"display_mode": display_mode,
		"player_name": player_name,
		"player_color": player_color,
	}
	# If we make any changes to the options, then we save them.
	var file =  FileAccess.open(options_save_location, FileAccess.WRITE)
	file.store_var(options_to_save.duplicate())
	file.close()
	
func load_options():
	# Need to load up the options on game start up. 
	# If no options are present, use the default values.
	if FileAccess.file_exists(options_save_location):
		var file = FileAccess.open(options_save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()

		scroll_rate = data.get("scroll_rate", 1.0)
		window_size = data.get("window_size", Vector2i(1920, 1080))
		display_mode = data.get("display_mode", Window.MODE_EXCLUSIVE_FULLSCREEN)
		player_name = data.get("player_name", "Player")
		player_color = data.get("player_color", "")
		
	apply_display_settings()

func apply_display_settings() -> void:
	var root_window = get_window()
	
	# Order matters: If switching to windowed, clear fullscreen modes first 
	# so the platform doesn't ignore the size assignment.
	if display_mode == Window.MODE_WINDOWED:
		root_window.mode = Window.MODE_WINDOWED
		root_window.size = window_size
		root_window.move_to_center()
	else:
		# Apply fullscreen nodes directly
		root_window.mode = display_mode as Window.Mode
