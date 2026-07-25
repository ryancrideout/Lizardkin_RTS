extends Control

@onready var portrait_rect = $SelectionPanelContent/PortraitRectangle
@onready var name_label = $SelectionPanelContent/NameLabel
@onready var health_label = $SelectionPanelContent/HealthLabel
@onready var more_label = $SelectionPanelContent/MoreLabel

func update_from_selection(selected: Array) -> void:
	if selected.is_empty():
		visible = false
		return
		
	visible = true
	var first_unit = selected[0]
	if not is_instance_valid(first_unit):
		visible = false
		return

	portrait_rect.texture = first_unit.stats.icon
	name_label.text = first_unit.stats.display_name
	# Added a space in front so the text reads nicely.
	health_label.text = " %d / %d" % [first_unit.health_component.value, first_unit.health_component.max_value]
	
	if selected.size() > 1:
		more_label.visible = true
		more_label.text = "+%d more" % (selected.size() - 1)
	else:
		more_label.visible = false
