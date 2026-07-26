extends Control

@onready var selection_panel = $HBoxContainer/SelectionPanel
@onready var command_card = $HBoxContainer/CommandCard
@onready var minimap_panel = $HBoxContainer/MinimapPanel

# This is so we can't see the other player's command cards.
var should_be_visible = true

func set_should_be_visible(boolean_value):
	should_be_visible = boolean_value
	if not should_be_visible:
		_hide_all_elements()

func _hide_all_elements():
	selection_panel.visible = false
	command_card.visible = false
	minimap_panel.visible = false
