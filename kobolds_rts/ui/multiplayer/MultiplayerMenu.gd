extends Control

const MAX_NAME_LENGTH := 16

@onready var name_edit: LineEdit = %NameEdit
@onready var color_dropdown: ColorPickerDropdown = %ColorPickerDropdown
@onready var create_button: Button = %CreateButton
@onready var find_button: Button = %FindButton
@onready var message_label: Label = %MessageLabel

func _ready() -> void:
	# Every way back here should land with the peer closed. Most paths already called
	# leave(); this catches the rest, and keeps "host -> leave -> host again" safe.
	if NetworkManager.is_online():
		NetworkManager.leave()
	name_edit.max_length = MAX_NAME_LENGTH
	name_edit.text = OptionsManager.player_name
	color_dropdown.select_color_id(OptionsManager.player_color)
	message_label.text = NetworkManager.take_message()  # e.g. "The host closed the game."
	_update_buttons()

func _on_name_edit_text_changed(_new_text: String) -> void:
	_update_buttons()

func _update_buttons() -> void:
	var has_name := not name_edit.text.strip_edges().is_empty()
	create_button.disabled = not has_name
	find_button.disabled = not has_name

# Create Game and Find Game read the name and color from OptionsManager, so this
# runs before leaving the screen.
func _save_profile() -> void:
	var player_name := name_edit.text.strip_edges()
	if not player_name.is_empty():
		OptionsManager.player_name = player_name
	OptionsManager.player_color = color_dropdown.get_selected_color_id()
	OptionsManager.save_options()

func _on_create_button_pressed() -> void:
	_save_profile()
	get_tree().change_scene_to_file(Screens.CREATE_GAME)

func _on_find_button_pressed() -> void:
	_save_profile()
	get_tree().change_scene_to_file(Screens.FIND_GAME)

func _on_back_button_pressed() -> void:
	_save_profile()
	get_tree().change_scene_to_file(Screens.TITLE)
