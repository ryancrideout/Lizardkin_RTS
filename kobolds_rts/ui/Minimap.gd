extends Control


signal minimap_left_clicked(world_position: Vector2)
signal minimap_right_clicked(world_position: Vector2)

@onready var redraw_timer = $RedrawTimer

var draw_rectangle: Rect2 = Rect2()
var is_dragging_camera: bool = false
var is_command_armed: bool = false
const BLIP_LENGTH: float = 2.0
const BACKGROUND_COLOR: Color = Color(0.1, 0.1, 0.12, 1.0)
const TERRAIN_LAYER_CUSTOM_DATA_NAME: String = "minimap_color"
const CAMERA_VIEW_COLOR: Color = Color(0.85, 0.85, 0.85, 0.9)
const CAMERA_VIEW_BORDER_WIDTH: float = 1.0

var terrain_texture: ImageTexture = null
var _tile_map_layers: Array = []
var camera_ref: Camera2D = null
var fog_of_war_ref: FogOfWar = null
var _blip_color_cache: Dictionary = {}

func _ready() -> void:
	redraw_timer.timeout.connect(_on_redraw_timer_timeout)
	_tile_map_layers = _find_tile_map_layers()

# Called externally by BaseMap._initialize_player_cameras(), after
# GameManager.map_width/map_height are set — see minimap_implementation_2026-07-25.md
# Correction 2 for why this can't run from _ready() instead.
func recalculate_draw_rect() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var draw_scale = min(size.x / map_size.x, size.y / map_size.y)
	var box_size = map_size * draw_scale
	var box_origin = (size - box_size) / 2.0
	draw_rectangle = Rect2(box_origin, box_size)
	_rebuild_terrain_snapshot()
	queue_redraw()

func _on_redraw_timer_timeout() -> void:
	queue_redraw()

func _draw() -> void:
	if GameManager.map_width == null or GameManager.map_height == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND_COLOR)
	if terrain_texture != null:
		draw_texture_rect(terrain_texture, draw_rectangle, false)
	if fog_of_war_ref != null and fog_of_war_ref.fog_texture != null:
		draw_texture_rect(fog_of_war_ref.fog_texture, draw_rectangle, false)
	_draw_camera_view_rect()
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit):
			continue
		var is_own_team: bool
		var minimap_pos = draw_rectangle.position + (unit.global_position / map_size) * draw_rectangle.size
		var blip_color: Color
		if unit.unit_owner == null:
			blip_color = Color.DIM_GRAY
			is_own_team = false
		else:
			#is_own_team = fog_of_war_ref != null and unit.unit_owner.team == fog_of_war_ref.local_team
			#var color_option = PlayerColorRegistry.get_option(unit.unit_owner.player_color)
			#if color_option == null:
				#continue
			#blip_color = _get_blip_color(unit.unit_owner.player_color)
			is_own_team = fog_of_war_ref != null and unit.unit_owner.team == fog_of_war_ref.local_team
			var cached_color = _get_blip_color(unit.unit_owner.player_color)
			if cached_color == null:
				continue
			blip_color = cached_color
		if not is_own_team and (fog_of_war_ref == null or not fog_of_war_ref.visible_enemy_units.has(unit)):
			continue
		var square_size = Vector2(BLIP_LENGTH * 2, BLIP_LENGTH * 2)
		# Offset the position so the square is centered on the unit coordinates
		var square_pos = minimap_pos - (square_size / 2)
		draw_rect(Rect2(square_pos, square_size), blip_color)

func _get_blip_color(player_color: String) -> Variant:
	if _blip_color_cache.has(player_color):
		return _blip_color_cache[player_color]
	var color_option = PlayerColorRegistry.get_option(player_color)
	if color_option == null:
		return null
	var resolved = color_option.material.get_shader_parameter("base_color")
	_blip_color_cache[player_color] = resolved
	return resolved

func _local_to_world(local_position: Vector2) -> Vector2:
	var local = local_position - draw_rectangle.position
	return (local / draw_rectangle.size) * Vector2(GameManager.map_width, GameManager.map_height)

func set_command_armed(armed: bool) -> void:
	is_command_armed = armed

func set_camera(camera: Camera2D) -> void:
	camera_ref = camera

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not draw_rectangle.has_point(event.position):
			return
		if event.is_pressed():
			if not is_command_armed:
				is_dragging_camera = true
			minimap_left_clicked.emit(_local_to_world(event.position))
		else:
			is_dragging_camera = false
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.is_pressed():
		if draw_rectangle.has_point(event.position):
			minimap_right_clicked.emit(_local_to_world(event.position))
	elif event is InputEventMouseMotion and is_dragging_camera:
		if draw_rectangle.has_point(event.position):
			minimap_left_clicked.emit(_local_to_world(event.position))

# Renders the map's terrain into a small cached Image once, instead of re-sampling
# every tile on every redraw. Call again any time terrain actually changes at
# runtime (e.g. a future rockslide/bridge-collapse mutates a TileMapLayer's cells)
# to refresh the snapshot on demand.
func _rebuild_terrain_snapshot() -> void:
	if draw_rectangle.size.x < 1.0 or draw_rectangle.size.y < 1.0:
		return
	if _tile_map_layers.is_empty():
		return
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var image_size = Vector2i(ceili(draw_rectangle.size.x), ceili(draw_rectangle.size.y))
	var image = Image.create_empty(image_size.x, image_size.y, false, Image.FORMAT_RGBA8)
	for y in image_size.y:
		for x in image_size.x:
			var fraction = Vector2(x, y) / Vector2(image_size)
			var world_pos = fraction * map_size
			image.set_pixel(x, y, _sample_terrain_color(world_pos))
	terrain_texture = ImageTexture.create_from_image(image)
	
# Checks each layer at this world position and keeps the last (highest z_index,
# visually "on top") one that actually has a tile there — so TerrainLayer's
# boulders correctly paint over the grass base layer where both exist.
func _sample_terrain_color(world_pos: Vector2) -> Color:
	var color = BACKGROUND_COLOR
	for layer in _tile_map_layers:
		if layer.tile_set == null:
			continue
		var cell = layer.local_to_map(world_pos)
		var tile_data = layer.get_cell_tile_data(cell)
		if tile_data == null:
			continue
		var layer_color = tile_data.get_custom_data(TERRAIN_LAYER_CUSTOM_DATA_NAME)
		if layer_color is Color:
			color = layer_color
	return color
	
func _find_tile_map_layers() -> Array:
	var tile_map_nodes = get_tree().get_nodes_in_group("TileMap")
	if tile_map_nodes.is_empty():
		return []
	var layers = []
	for child in tile_map_nodes[0].get_children():
		if child is TileMapLayer:
			layers.append(child)
	# Sort so a higher z_index (visually on top, e.g. TerrainLayer) is sampled last
	# and wins over a lower one (e.g. the grass base) at the same cell.
	layers.sort_custom(func(a, b): return a.z_index < b.z_index)
	return layers

# Draws a grey outline over the portion of the map the local camera is
# currently rendering (minus the strip the Command Card covers), so the
# minimap can be read against the main view. Polled from _draw() on the
# existing RedrawTimer cadence — Camera.gd emits no movement signal.
func _draw_camera_view_rect() -> void:
	if camera_ref == null or camera_ref.width == null or camera_ref.height == null:
		return
	var center = camera_ref.get_screen_center_position()
	var visible_height = camera_ref.height - camera_ref.reserved_strip_height_world
	var world_view_rect = Rect2(
		Vector2(center.x - camera_ref.width / 2.0, center.y - camera_ref.height / 2.0),
		Vector2(camera_ref.width, visible_height)
	)
	var map_size = Vector2(GameManager.map_width, GameManager.map_height)
	var minimap_view_rect = Rect2(
		draw_rectangle.position + (world_view_rect.position / map_size) * draw_rectangle.size,
		(world_view_rect.size / map_size) * draw_rectangle.size
	)
	minimap_view_rect = minimap_view_rect.intersection(draw_rectangle)
	draw_rect(minimap_view_rect, CAMERA_VIEW_COLOR, false, CAMERA_VIEW_BORDER_WIDTH)

func set_fog_of_war(fog: FogOfWar) -> void:
	fog_of_war_ref = fog
