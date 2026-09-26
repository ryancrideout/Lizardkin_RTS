extends Node2D

class_name FogOfWar

const TILE_SIZE := 32.0
const UNEXPLORED_COLOR := Color(0, 0, 0, 1.0)
const EXPLORED_COLOR := Color(0, 0, 0, 0.55)
const VISIBLE_COLOR := Color(0, 0, 0, 0.0)

@onready var update_timer = $UpdateTimer

var local_team: int = 0
var should_be_visible := true
var grid_size := Vector2i.ZERO
var explored_cells: Dictionary = {}
var currently_visible_cells: Dictionary = {}
var visible_enemy_units: Dictionary = {}
var fog_texture: ImageTexture = null
var fog_image: Image = null

func _ready() -> void:
	update_timer.timeout.connect(_on_update_timer_timeout)
	update_timer.stop() # started explicitly by initialize(), one map dimensions are known.

# Called externally by BaseMap._initialize_player_cameras(), same reason
# Camera.set_camera_parameters()/Minimap.recalculate_draw_rect() are called from
# there instead of _ready() — GameManager.map_width/map_height aren't set yet
# this early. See minimap_groundwork.md's Correction 2 for the original bug this avoids.
func initialize(team: int, initial_explored_cells: Dictionary = {}) -> void:
	local_team = team
	grid_size = Vector2i(ceili(GameManager.map_width / TILE_SIZE), ceili(GameManager.map_height / TILE_SIZE))
	explored_cells = initial_explored_cells.duplicate()
	fog_image = Image.create_empty(grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8)
	fog_image.fill(UNEXPLORED_COLOR)
	for cell in explored_cells:
		fog_image.set_pixel(cell.x, cell.y, EXPLORED_COLOR)
	fog_texture = ImageTexture.create_from_image(fog_image)
	if should_be_visible:
		update_timer.start()
		_on_update_timer_timeout()
		
func set_should_be_visible(value: bool) -> void:
	should_be_visible = value
	visible = value

func _on_update_timer_timeout() -> void:
	var team_units := []
	var enemy_units := []
	# var team_units := _get_local_team_units()
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		if unit.unit_owner != null and unit.unit_owner.team == local_team:
			team_units.append(unit)
		else:
			enemy_units.append(unit)
	var previously_visible_cells := currently_visible_cells
	_stamp_vision(team_units)
	_update_enemy_unit_visibility(team_units, enemy_units)
	# _rebuild_fog_texture()
	_update_fog_texture(previously_visible_cells)

#func _get_local_team_units() -> Array:
	#var units := []
	#for unit in get_tree().get_nodes_in_group("Unit"):
		#if is_instance_valid(unit) and unit.unit_owner != null and unit.unit_owner.team == local_team:
			#units.append(unit)
	#return units

func _update_enemy_unit_visibility(team_units: Array, enemy_units: Array) -> void:
	var currently_seen: Dictionary = {}
	for unit in team_units:
		for seen in unit.units_in_vision_range:
			if is_instance_valid(seen):
				currently_seen[seen] = true
				
	var next_visible_enemy_units: Dictionary = {}
	for unit in enemy_units:
		if not is_instance_valid(unit):
			continue
		#if unit.unit_owner != null and unit.unit_owner.team == local_team:
			#continue # always show my own team's units
		
		var should_show := currently_seen.has(unit)
		if not should_show and unit.is_dying() and visible_enemy_units.has(unit):
			should_show = true
		
		unit.visible = should_show
		if should_show:
			next_visible_enemy_units[unit] = true
	
	visible_enemy_units = next_visible_enemy_units

#func _rebuild_fog_texture() -> void:
	#var image := Image.create_empty(grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8)
	#for y in grid_size.y:
		#for x in grid_size.x:
			#var cell := Vector2i(x, y)
			#var color: Color
			#if currently_visible_cells.has(cell):
				#color = VISIBLE_COLOR
			#elif explored_cells.has(cell):
				#color = EXPLORED_COLOR
			#else:
				#color = UNEXPLORED_COLOR
			#image.set_pixel(x, y, color)
	## Create the texture if it doesn't exist, otherwise, update it.
	#if fog_texture == null:
		#fog_texture = ImageTexture.create_from_image(image)
	#else:
		#fog_texture.update(image)
	#queue_redraw()
	
func _update_fog_texture(previously_visible_cells: Dictionary) -> void:
	var dirty := false
	for cell in currently_visible_cells:
		if not previously_visible_cells.has(cell):
			fog_image.set_pixel(cell.x, cell.y, VISIBLE_COLOR)
			dirty = true
	for cell in previously_visible_cells:
		if not currently_visible_cells.has(cell):
			# Anything that was visible is already in explored_cells, so it
			# falls back to EXPLORED_COLOR, never back to UNEXPLORED_COLOR.
			fog_image.set_pixel(cell.x, cell.y, EXPLORED_COLOR)
			dirty = true
	if dirty:
		fog_texture.update(fog_image)
		queue_redraw()

func _stamp_vision(team_units: Array) -> void:
	# currently_visible_cells.clear()
	# Reassign, don't clear(): _on_update_timer_timeout() holds the old dict as
	# previously_visible_cells for the incremental texture diff.
	currently_visible_cells = {}
	for unit in team_units:
		if not is_instance_valid(unit):
			continue
		var center_cell := Vector2i(unit.global_position / TILE_SIZE)
		var radius_cells := int(ceil(unit.stats.vision_range / TILE_SIZE))
		for y in range(center_cell.y - radius_cells, center_cell.y + radius_cells + 1):
			for x in range(center_cell.x - radius_cells, center_cell.x + radius_cells + 1):
				var cell := Vector2i(x, y)
				if cell.x < 0 or cell.y < 0 or cell.x >= grid_size.x or cell.y >= grid_size.y:
					continue
				var cell_center := Vector2(cell) * TILE_SIZE + Vector2(TILE_SIZE, TILE_SIZE) / 2.0
				if cell_center.distance_to(unit.global_position) <= unit.stats.vision_range:
					currently_visible_cells[cell] = true
					explored_cells[cell] = true

func _draw() -> void:
	if fog_texture == null:
		return
	draw_texture_rect(fog_texture, Rect2(Vector2.ZERO, Vector2(GameManager.map_width, GameManager.map_height)), false)
