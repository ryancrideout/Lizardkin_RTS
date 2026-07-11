@tool
extends Node2D

class_name UnitSpawner

@export var unit_scene: PackedScene
@export var unit_count: int = 200
@export var player_id_for_units: int = 0
@export var columns: int = 20
@export var spacing: Vector2 = Vector2(24, 24)

func _ready() -> void:
	if Engine.is_editor_hint():
		_clear_preview_children()
	for i in unit_count:
		var unit = unit_scene.instantiate()
		@warning_ignore("integer_division")
		unit.position = position + Vector2(i % columns, i / columns) * spacing
		unit.player_id = player_id_for_units
		get_parent().add_child(unit)
		
func _clear_preview_children():
	'''
	The Big Catch: Fixing the Code ProvidedThe snippet you were given has a critical bug that will crash your Godot editor or create a massive mess.The Parent Loop: The script uses get_parent().add_child(unit). If it runs inside the editor, it will permanently inject hundreds of units into your map scene file, bloat your save file, and crash the editor when it tries to clear them.Missing Preview Code: The _clear_preview_children() function is completely missing.Here is the corrected, production-ready version of that script. It uses add_child(unit) instead of the parent, and cleanly handles editor previews so your editor stays fast and lag-free.gdscript@tool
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
		if not unit_scene:
			return
			
		for i in unit_count:
			var unit = unit_scene.instantiate()
			
			# Position relative to this spawner
			unit.position = Vector2(i % columns, i / columns) * spacing
			unit.player_id = player_id_for_units
			
			# If it's just a visual preview, disable its logic so it doesn't throw errors
			if is_preview:
				unit.set_process(false)
				unit.set_physics_process(false)
				
			add_child(unit)

	func _clear_preview_children() -> void:
		for child in get_children():
			child.queue_free()
		
	Why the set(value) parts were added:
	The setters ensure that the moment you change the number 200 to 400
	 in your inspector side-panel, the grid updates instantly on your 
	screen without needing to reload the scene.
	'''
	pass
