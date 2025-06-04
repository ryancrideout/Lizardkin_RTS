extends Control

@onready var scroll_rate_slider = $ScrollRateSlider

func _ready():
	# Make sure that the option values are up to date.
	scroll_rate_slider.value = OptionsManager.scroll_rate

func _on_ScrollRateSlider_drag_ended(value_changed: bool) -> void:
	if value_changed:
		OptionsManager.scroll_rate = scroll_rate_slider.value
