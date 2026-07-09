extends Node

@export var maps: Array[MapInfo] = []

func get_maps(category: MapInfo.Category) -> Array[MapInfo]:
	return maps.filter(func(map): return map.category == category)
