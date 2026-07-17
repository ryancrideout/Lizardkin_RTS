@tool
extends Node2D

class_name UnitSpawner

@export var unit_scene: PackedScene:
			set(value):
				unit_scene = value
				if Engine.is_editor_hint():
					_update_preview()
					
@export var unit_count: int = 200:
			set(value):
				unit_count = value
				if Engine.is_editor_hint():
					_update_preview()
					
@export var player_id_for_units: int = 0
@export var columns: int = 20:
			set(value):
				columns = value
				if Engine.is_editor_hint():
					_update_preview()
					
@export var spacing: Vector2 = Vector2(24, 24):
			set(value):
				spacing = value
				if Engine.is_editor_hint():
					_update_preview()

func _ready() -> void:
	# If the game is actually running, build the real units
	if not Engine.is_editor_hint():
		_spawn_units(false)
	else:
		_update_preview()

func _update_preview() -> void:
	_clear_preview_children()
	if unit_scene:
		_spawn_units(true)

func _spawn_units(is_preview: bool) -> void:
	# Guard: Ensure the scene is ready, inside the tree, and has a parent
	if not is_inside_tree() or not get_parent():
		return
	
	if not unit_scene:
		return
	
	for i in unit_count:
		var unit = unit_scene.instantiate()
		
		# Position relative to this spawner
		@warning_ignore("integer_division")
		unit.position = position + Vector2(i % columns, i / columns) * spacing
		unit.player_id = player_id_for_units
		
		# If it's just a visual preview, disable its logic so it doesn't throw errors.
		if is_preview:
			unit.set_process(false)
			unit.set_physics_process(false)
		
		# Safety checks so the editor doesn't complain at me.
		if get_parent().has_method("add_child") and get_parent().has_method("set_unit_owner"):
			get_parent().add_child.call_deferred(unit)
			# get_parent().set_unit_owner.call_deferred(unit)
			get_parent().call_deferred("set_unit_owner", unit)

func _clear_preview_children():
	for child in get_children():
		child.queue_free()
