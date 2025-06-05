extends Control

@onready var scroll_rate_slider = $ScrollRateSlider
var previous_scene

func _ready():
	# Make sure that the option values are up to date.
	scroll_rate_slider.value = OptionsManager.scroll_rate

func set_previous_scene(old_scene):
	previous_scene = old_scene

func _on_ScrollRateSlider_drag_ended(value_changed: bool) -> void:
	if value_changed:
		OptionsManager.scroll_rate = scroll_rate_slider.value

func _on_DoneButton_pressed() -> void:
	var present_scene = get_tree().current_scene
	previous_scene.visible = true
	get_tree().set_current_scene(previous_scene)
	
	# Hide this scene
	present_scene.queue_free()
