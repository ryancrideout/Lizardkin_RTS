extends Control

@onready var portrait_rect = $SelectionPanelContent/PortraitRectangle
@onready var name_label = $SelectionPanelContent/NameLabel
@onready var health_label = $SelectionPanelContent/HealthLabel
@onready var more_label = $SelectionPanelContent/MoreLabel

var _tracked_health_component: HealthComponent = null

func update_from_selection(selected: Array) -> void:
	var first_unit = selected[0] if not selected.is_empty() else null
	if first_unit != null and not is_instance_valid(first_unit):
		first_unit = null
		
	if first_unit == null:
		_untrack_health_component()
		_clear_display()
		return

	portrait_rect.texture = first_unit.stats.icon
	name_label.text = first_unit.stats.display_name
	_track_health_component(first_unit.health_component)
	_update_health_label()
	
	if selected.size() > 1:
		more_label.visible = true
		more_label.text = " +%d more" % (selected.size() - 1)
	else:
		more_label.visible = false

func _clear_display() -> void:
	portrait_rect.texture = null
	name_label.text = ""
	health_label.text = ""
	more_label.visible = false

func _track_health_component(new_health_component: HealthComponent) -> void:
	if new_health_component == _tracked_health_component:
		return
	_untrack_health_component()
	_tracked_health_component = new_health_component
	_tracked_health_component.value_changed.connect(_on_tracked_health_changed)
	
func _untrack_health_component() -> void:
	if _tracked_health_component != null and is_instance_valid(_tracked_health_component):
		_tracked_health_component.value_changed.disconnect(_on_tracked_health_changed)
	_tracked_health_component = null

func _on_tracked_health_changed(_new_value: float) -> void:
	_update_health_label()

func _update_health_label() -> void:
	# Added a space in front so the text reads nicely.
	health_label.text = " %d / %d" % [_tracked_health_component.value, _tracked_health_component.max_value]

	
