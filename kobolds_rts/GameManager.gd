extends Node

var Players = {}

# Width and Height are in pixels
var map_width
var map_height

# Menu related variables
const SINGLE_PLAYER = "single_player"
const MULTI_PLAYER = "multi_player"
# Default to Single Player unless otherwise specified.
var game_type = SINGLE_PLAYER

func _set_game_type(string):
	match string:
		SINGLE_PLAYER:
			game_type = SINGLE_PLAYER
		MULTI_PLAYER:
			game_type = MULTI_PLAYER

func get_game_type() -> String:
	return game_type
