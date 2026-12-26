extends GutTest

const Registry := preload("res://src/globals/MapRegistry.gd")

func _map(map_name: String, category: MapInfo.Category, min_players: int, dev_only := false) -> MapInfo:
	var map := MapInfo.new()
	map.display_name = map_name
	map.scene_path = "res://%s.tscn" % map_name
	map.category = category
	map.min_players = min_players
	map.dev_only = dev_only
	return map

# Untyped on purpose: typed as Node, calls to the registry's own functions don't compile.
func _registry(maps: Array[MapInfo]):
	var registry = autofree(Registry.new())
	registry.maps = maps
	return registry

func test_single_player_maps_skip_two_player_maps():
	var registry = _registry([
		_map("Duel", MapInfo.Category.SKIRMISH, 2),
		_map("Bounty", MapInfo.Category.CUSTOM_SCENARIO, 1),
	] as Array[MapInfo])
	assert_true(registry.get_single_player_maps(MapInfo.Category.SKIRMISH).is_empty())
	assert_eq(registry.get_single_player_maps(MapInfo.Category.CUSTOM_SCENARIO).size(), 1)

func test_single_player_maps_stay_in_their_category():
	var registry = _registry([
		_map("Solo Skirmish", MapInfo.Category.SKIRMISH, 1),
		_map("Bounty", MapInfo.Category.CUSTOM_SCENARIO, 1),
	] as Array[MapInfo])
	var skirmish: Array = registry.get_single_player_maps(MapInfo.Category.SKIRMISH)
	assert_eq(skirmish.size(), 1)
	assert_eq(skirmish[0].display_name, "Solo Skirmish")

func test_debug_build_shows_dev_only_maps():
	# Tests run in the editor, which is a debug build. Release filtering is a by-hand check (Part 6).
	var registry = _registry([_map("Test", MapInfo.Category.CUSTOM_SCENARIO, 1, true)] as Array[MapInfo])
	assert_eq(registry.visible_maps().size(), 1)

func test_lookup_finds_dev_only_maps():
	var registry = _registry([_map("Test", MapInfo.Category.CUSTOM_SCENARIO, 1, true)] as Array[MapInfo])
	assert_not_null(registry.get_map_by_scene_path("res://Test.tscn"))
