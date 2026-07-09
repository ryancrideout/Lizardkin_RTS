extends Node

@export var options: Array[PlayerColorOption] = []

func get_options(id: String) -> PlayerColorOption:
	for option in options:
		if option.id == id:
			return option
	return null
