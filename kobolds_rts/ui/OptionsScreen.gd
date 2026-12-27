extends Control

@onready var scroll_rate_slider = $ScrollRateSlider
@onready var screen_resolution_option_button = $ScreenResolutionOptionButton
@onready var display_mode_option_button = $DisplayModeOptionButton

# Display-mode choices shown in the dropdown. OptionsManager.RESOLUTION_PRESETS
# already exists for the resolution dropdown — there's no equivalent list for
# display modes yet, so it's defined here since it's UI-label data, not saved state.
const DISPLAY_MODE_OPTIONS = [
	{"label": "Windowed", "mode": Window.MODE_WINDOWED},
	{"label": "Fullscreen", "mode": Window.MODE_FULLSCREEN},
	{"label": "Exclusive Fullscreen", "mode": Window.MODE_EXCLUSIVE_FULLSCREEN},
]

var previous_scene
var pause_menu

func _ready():
	# Make sure that the option values are up to date.
	scroll_rate_slider.value = OptionsManager.scroll_rate
	_populate_resolution_options()
	_populate_display_mode_options()
	_update_resolution_control_availability()
	if OS.has_feature("web"):
		for node in [$ScreenResolutionLabel, screen_resolution_option_button, $DisplayModeLabel, display_mode_option_button]:
			node.visible = false

func _update_resolution_control_availability() -> void:
	screen_resolution_option_button.disabled = (OptionsManager.display_mode != Window.MODE_WINDOWED)

func set_previous_scene(old_scene):
	previous_scene = old_scene
	
# If coming here from a pause menu, we need to know which one it is
# so we can reveal it when we go back.
func set_pause_menu(pause_node):
	pause_menu = pause_node

func _on_ScrollRateSlider_drag_ended(value_changed: bool) -> void:
	if value_changed:
		OptionsManager.scroll_rate = scroll_rate_slider.value

func _on_DoneButton_pressed() -> void:
	OptionsManager.save_options()
	var present_scene = get_tree().current_scene
	previous_scene.visible = true
	if pause_menu != null:
		pause_menu.reveal_menu()
		# Again, an ugly way of doing this but I think this is the simplest way to go about this.
		# Remember, it's Canvas Layer and then the Player.
		pause_menu.get_parent().get_parent().camera.zoom = pause_menu.zoom_level
		pause_menu.get_parent().get_parent().camera.position = pause_menu.camera_position
	get_tree().set_current_scene(previous_scene)
	# Note if we're calling this from a title screen, nothing of 
	# consequence should happen.
	GameManager.reveal_player_score_huds()
	GameManager.reveal_player_command_card_uis()
	
	# Hide this scene
	present_scene.queue_free()

func _populate_resolution_options() -> void:
	screen_resolution_option_button.clear()
	for i in OptionsManager.RESOLUTION_PRESETS.size():
		var preset: Vector2i = OptionsManager.RESOLUTION_PRESETS[i]
		screen_resolution_option_button.add_item("%dx%d" % [preset.x, preset.y])
		screen_resolution_option_button.set_item_metadata(i, preset)
		if preset == OptionsManager.window_size:
			screen_resolution_option_button.select(i)

func _populate_display_mode_options() -> void:
	display_mode_option_button.clear()
	for i in DISPLAY_MODE_OPTIONS.size():
		var entry: Dictionary = DISPLAY_MODE_OPTIONS[i]
		display_mode_option_button.add_item(entry.label)
		display_mode_option_button.set_item_metadata(i, entry.mode)
		if entry.mode == OptionsManager.display_mode:
			display_mode_option_button.select(i)

func _on_screen_resolution_option_button_item_selected(index: int) -> void:
	OptionsManager.window_size = screen_resolution_option_button.get_item_metadata(index)
	OptionsManager.apply_display_settings()

func _on_display_mode_option_button_item_selected(index: int) -> void:
	OptionsManager.display_mode = display_mode_option_button.get_item_metadata(index)
	OptionsManager.apply_display_settings()
	_update_resolution_control_availability()
