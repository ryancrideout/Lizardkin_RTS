extends Resource

class_name MapInfo

enum Category { SKIRMISH, CUSTOM_SCENARIO }

@export var display_name: String
@export var scene_path: String
@export var category: Category = Category.CUSTOM_SCENARIO
@export var min_players: int = 1
@export var max_players: int = 1
@export var thumbnail: Texture2D = null
@export var for_multiplayer: bool = false
