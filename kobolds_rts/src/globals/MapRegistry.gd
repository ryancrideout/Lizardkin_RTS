extends Node

@export var maps: Array[MapInfo] = []

# Maps players can see in this build. A release export hides dev_only maps; the editor
# and debug exports show everything.
func visible_maps() -> Array[MapInfo]:
	if OS.is_debug_build():
		return maps
	return maps.filter(func(map): return not map.dev_only)

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return visible_maps().filter(func(map): return map.category == category)

# Every map flagged for_multiplayer, whatever its category.
func get_multiplayer_maps() -> Array[MapInfo]:
	return visible_maps().filter(func(map): return map.for_multiplayer)

# The lobby only syncs the scene path (it's what load_match needs), so screens look the
# rest up here. Null means this build doesn't have that map. Searches every map, hidden
# or not: this is a lookup, not a menu.
func get_map_by_scene_path(scene_path: String) -> MapInfo:
	for map in maps:
		if map.scene_path == scene_path:
			return map
	return null

# Maps one player can start from the single player menu, in a category. Includes maps that
# are also multiplayer (Bounty). MapSetup lists these; SinglePlayerMenu hides a category's
# button when there are none.
func get_single_player_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return get_maps(category).filter(func(map): return map.min_players <= 1)
