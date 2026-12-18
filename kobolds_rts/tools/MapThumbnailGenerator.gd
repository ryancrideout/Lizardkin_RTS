extends Node

# Dev tool. Open MapThumbnailGenerator.tscn and press F6 to (re)write a thumbnail PNG for
# every map in MapRegistry. Renders only the tilemap: no units, no fog, no UI.

const OUTPUT_DIR := "res://assets/map_thumbnails"
const THUMBNAIL_SIZE := 256   # longest side, in pixels
const TILE_SIZE := 32

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUTPUT_DIR)
	for map_info in MapRegistry.maps:
		await _render(map_info)
	get_tree().quit()

func _render(map_info: MapInfo) -> void:
	# The map is never added to the tree, so BaseMap._ready() doesn't run and no match starts.
	var map: Node = load(map_info.scene_path).instantiate()
	var tile_map := _find_tile_map(map)
	if tile_map == null:
		push_warning("%s has no node in the TileMap group" % map_info.display_name)
		map.free()
		return

	var used := Rect2i()
	for layer in tile_map.get_children():
		if layer is TileMapLayer:
			used = layer.get_used_rect() if used.size == Vector2i.ZERO else used.merge(layer.get_used_rect())
	var world := Rect2(used.position * TILE_SIZE, used.size * TILE_SIZE)
	var image_scale := THUMBNAIL_SIZE / maxf(world.size.x, world.size.y)

	var viewport := SubViewport.new()
	viewport.size = Vector2i((world.size * image_scale).ceil())
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	viewport.canvas_transform = Transform2D(0.0, Vector2.ONE * image_scale, 0.0, -world.position * image_scale)
	tile_map.owner = null
	map.remove_child(tile_map)
	viewport.add_child(tile_map)

	# Two frames: one for the TileMapLayers to build, one to draw them.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw

	var path := "%s/%s.png" % [OUTPUT_DIR, map_info.scene_path.get_file().get_basename()]
	var error := viewport.get_texture().get_image().save_png(path)
	print("%s -> %s (%s)" % [map_info.display_name, path, error_string(error)])
	viewport.queue_free()
	map.free()

func _find_tile_map(map: Node) -> Node:
	for child in map.get_children():
		if child.is_in_group("TileMap"):
			return child
	return null
