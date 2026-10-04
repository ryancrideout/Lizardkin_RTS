extends TileMapLayer

@onready var terrain_layer = $"../TerrainLayer"

#func _use_tile_data_runtime_update(coords: Vector2i) -> bool:
	#if coords in terrain_layer.get_used_cells():
		#return true
	#return false
	#
#func _tile_data_runtime_update(_coords: Vector2i, tile_data: TileData) -> void:
	#tile_data.set_navigation_polygon(0, null)

# Per-tile navigation makes one navmesh polygon per tile (~64k on StressTestMap),
# and every path query pays for all of them (~25 ms each). Instead, merge the
# walkable tiles and bake a single navmesh once at load.
# 0.0 matches the old per-tile behaviour. Raising it (e.g. 8.0, the Lizardkin
# body radius) keeps paths off boulder corners, but check ExpeditionBridge's
# bridge still has navmesh across it if you do.
const NAV_AGENT_RADIUS := 8.0

func _ready() -> void:
	navigation_enabled = false
	_bake_navigation()

func _bake_navigation() -> void:
	var start_msec := Time.get_ticks_msec()
	var half := Vector2(tile_set.tile_size) / 2.0

	# Cells covered by terrain (e.g., boulders) are never walkable.
	var blocked := {}
	for cell in terrain_layer.get_used_cells():
		blocked[cell] = true

	var source := NavigationMeshSourceGeometryData2D.new()
	var rect := get_used_rect()
	for y in range(rect.position.y, rect.end.y):
		var run_start := -1
		# Loop one past the end so the last run in the row always gets closed.
		for x in range(rect.position.x, rect.end.x + 1):
			var cell := Vector2i(x, y)
			var nav_poly: NavigationPolygon = null
			if x < rect.end.x and not blocked.has(cell):
				var data := get_cell_tile_data(cell)
				if data:
					nav_poly = data.get_navigation_polygon(0)
			if nav_poly != null and _is_full_tile(nav_poly, half):
				if run_start == -1:
					run_start = x
				continue
			# The run of full tiles (if any) ended here: add it as one rectangle.
			if run_start != -1:
				_add_run(source, Vector2i(run_start, y), x - run_start, half)
				run_start = -1
			# Partial tiles (shorelines, bridge edges) keep their exact shape.
			if nav_poly != null:
				_add_tile_polygons(source, cell, nav_poly)

	var nav_polygon := NavigationPolygon.new()
	nav_polygon.agent_radius = NAV_AGENT_RADIUS
	NavigationServer2D.bake_from_source_geometry_data(nav_polygon, source)

	var region := NavigationRegion2D.new()
	region.navigation_layers = tile_set.get_navigation_layer_layers(0)
	region.navigation_polygon = nav_polygon
	add_child(region)
	print("[nav] %s: baked %d polygons in %d ms" % [get_parent().name, nav_polygon.get_polygon_count(), Time.get_ticks_msec() - start_msec])

func _is_full_tile(nav_poly: NavigationPolygon, half: Vector2) -> bool:
	# True for the plain square tile polygon (corners at +/- half a tile).
	var vertices := nav_poly.get_vertices()
	if vertices.size() != 4:
		return false
	for vertex in vertices:
		if not (is_equal_approx(absf(vertex.x), half.x) and is_equal_approx(absf(vertex.y), half.y)):
			return false
	return true

func _add_run(source: NavigationMeshSourceGeometryData2D, first_cell: Vector2i, length: int, half: Vector2) -> void:
	var top_left := map_to_local(first_cell) - half
	var size := Vector2(length * half.x * 2.0, half.y * 2.0)
	source.add_traversable_outline(PackedVector2Array([
		top_left,
		top_left + Vector2(size.x, 0.0),
		top_left + size,
		top_left + Vector2(0.0, size.y),
	]))

func _add_tile_polygons(source: NavigationMeshSourceGeometryData2D, cell: Vector2i, nav_poly: NavigationPolygon) -> void:
	var center := map_to_local(cell)
	var vertices := nav_poly.get_vertices()
	for i in nav_poly.get_polygon_count():
		var outline := PackedVector2Array()
		for index in nav_poly.get_polygon(i):
			outline.append(center + vertices[index])
		source.add_traversable_outline(outline)
