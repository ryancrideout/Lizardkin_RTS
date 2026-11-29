extends Node

@export var maps: Array[MapInfo] = []

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return maps.filter(func(map): return map.category == category)

# Every map flagged for_multiplayer, whatever its category.
func get_multiplayer_maps() -> Array[MapInfo]:
	return maps.filter(func(map): return map.for_multiplayer)

# The lobby only syncs the scene path (it's what load_match needs), so screens look the
# rest up here. Null means this build doesn't have that map.
func get_map_by_scene_path(scene_path: String) -> MapInfo:
	for map in maps:
		if map.scene_path == scene_path:
			return map
	return null
