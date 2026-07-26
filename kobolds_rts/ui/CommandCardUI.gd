extends Control

@onready var selection_panel = $HBoxContainer/SelectionPanel
@onready var command_card = $HBoxContainer/CommandCard
@onready var minimap_panel = $HBoxContainer/MinimapPanel

signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)


# This is so we can't see the other player's command cards.
var should_be_visible = true

func _ready() -> void:
	minimap_panel.minimap_left_clicked.connect(func(world_position): minimap_left_clicked.emit(world_position))
	minimap_panel.minimap_right_clicked.connect(func(world_position): minimap_right_clicked.emit(world_position))

func set_should_be_visible(boolean_value):
	should_be_visible = boolean_value
	if not should_be_visible:
		_hide_all_elements()

func _hide_all_elements():
	selection_panel.visible = false
	command_card.visible = false
	minimap_panel.visible = false
