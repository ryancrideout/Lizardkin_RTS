extends TileMapLayer

@onready var terrain_layer = $"../TerrainLayer"

func _use_tile_data_runtime_update(coords: Vector2i) -> bool:
	if coords in terrain_layer.get_used_cells():
		return true
	return false
	
func _tile_data_runtime_update(_coords: Vector2i, tile_data: TileData) -> void:
	tile_data.set_navigation_polygon(0, null)
