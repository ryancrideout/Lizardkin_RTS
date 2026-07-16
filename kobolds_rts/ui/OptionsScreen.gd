extends Control

@onready var scroll_rate_slider = $ScrollRateSlider
var previous_scene
var pause_menu

func _ready():
	# Make sure that the option values are up to date.
	scroll_rate_slider.value = OptionsManager.scroll_rate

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
	
	# Hide this scene
	present_scene.queue_free()


func _on_screen_resolution_option_button_item_selected(index: int) -> void:
	print(index)
	pass # Replace with function body.


func _on_display_mode_option_button_item_selected(index: int) -> void:
	print(index)
	pass # Replace with function body.
