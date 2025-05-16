extends Node

const save_location = "user://SaveFile.json"

var contents_to_save: Dictionary = {
	"TileMapLocation": "",
	"Units": [],
	"Players": [],
	"ScoreManagers": [],
	"GameManager": {}, # May not be necessary? We'll see.
}

var unit_data: Dictionary = {
	
}

var player_data: Dictionary = {
	"player_id": 0,
	"player_color": "",
	"network_id": 0,
	"team": 0,
	"camera_position": Vector2.ZERO,
	# I don't think we need to save selected or weakref_selected,
	# But we do need to make sure they're initialized when units are loaded.
	
	# Don't think we need command_list stuff either as it's often empty, but it's
	# something to keep in mind.
	
	# We DO need camera stuff though.
}

var game_manager_data: Dictionary = {
	"game_type": "",
	"Players": [],
	"Teams": [],
}

var score_manager_data: Dictionary = {
	
}

func save_game():
	var file =  FileAccess.open(save_location, FileAccess.WRITE)
	file.store_var(contents_to_save.duplicate())
	file.close()
	
	# Clear the contents after we saved the game, so we can save again!
	_clear_contents_to_save()
	
func load_game():
	if FileAccess.file_exists(save_location):
		var file = FileAccess.open(save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()
		
		var save_data = data.duplicate()
		# print(save_data.TileMap) # This works!!
		# print(save_data) # This works!!
		"""
		{ "TileMapLocation": "res://maps/SingleplayerTestMap/SingleplayerTestMapTileMap.tscn", 
		"Units": [], 
		"Players": [
			{ "player_id": 0, 
			"player_color": "orange", 
			"network_id": 1, 
			"team": 0, 
			"camera_position": (240.0, 135.0) }
			], 
		"ScoreManagers": [], 
		"GameManager": { 
			"game_type": "single_player", 
			"Players": [
				{ "name": "Default Player", 
				"id": 1, 
				"player_id": 0, 
				"color": <null>,
				 "team": 0 }
				], 
			"Teams": [] } }
		"""
		# TODO: Put this into a function?
		# Initialize the Base Map, we'll use this a foundation.
		
		var BaseMapScene = preload("res://maps/templates/BaseMap.tscn")
		var base_map = BaseMapScene.instantiate()
		base_map.is_loaded_from_save = true
		# TODO: Add this to the root tree later - Have to add the variables later.
		# TODO: Change the BaseMap _ready function to have different properties if
		#       we're loading from a save file.
		# base_map.set_variable(value)
		# get_tree().root.add_child(base_map)
		
		# Add the tile map to the base map.
		var TileMapScene = load(save_data.TileMapLocation)
		var tile_map = TileMapScene.instantiate()
		base_map.add_child(tile_map)

		# Set Game Manager Information - first we clear it.
		GameManager.clear_data()
		GameManager.load_data(save_data.GameManager)
		
		# Initialize the players
		var PlayerScene = preload("res://src/player/Player.tscn")
		#for player in save_data.Players:
			#var player_object = PlayerScene.instantiate()
			## Set player data. player_object.load_data()
			## Maybe try adding the players later?
			#base_map.add_child(player_object)
			
		# Add the base_map to the root current scene or whatever
		# and make it the default one.
		var present_scene = get_tree().current_scene
		get_tree().root.add_child(base_map)
		get_tree().set_current_scene(base_map)
		# scene_tree.change_scene_to_file(base_map)
		
		# print(base_map.get_children())
		# [SingleplayerTestMapTileMap:<Node2D#61270394680>, Player:<Node2D#61320726326>]

		# print(get_tree().root)
		# get_tree().root.remove_child(present_scene)
		present_scene.queue_free()
		# present_scene.hide()
		# self.hide()


func _clear_contents_to_save():
	# Empty out "contents_to_save" as well as other relevant data needed for saving.
	contents_to_save = {
		"TileMapLocation": "",
		"Units": [],
		"Players": [],
		"ScoreManagers": [],
		"GameManager": {},
	}
	
	game_manager_data = {
		"game_type": "",
		"Players": [],
		"Teams": [],
	}

func save_tilemap_location(tilemap_location: String):
	contents_to_save.TileMapLocation = tilemap_location
	
func save_game_manager_data():
	# GameManager data is global, so we can just save the information here.
	var game_manager_data_copy = game_manager_data.duplicate()
	game_manager_data_copy.game_type = GameManager.game_type
	
	# Save Player data in Game Manager
	for player_id in GameManager.Players.keys():
		var game_manager_player_data = GameManager.Players[player_id].duplicate()
		game_manager_data_copy.Players.append(game_manager_player_data)

	contents_to_save.GameManager = game_manager_data_copy
	
	# TODO: Save Team Data... which somehow means keeping track of
	#       Score Manager data as well.

func save_player_data(player):
	var player_data_copy = player_data.duplicate()
	
	player_data_copy.player_id = player.player_id
	player_data_copy.player_color = player.player_color
	player_data_copy.network_id = player.network_id
	player_data_copy.team = player.team
	player_data_copy.camera_position = player.camera.position

	contents_to_save.Players.append(player_data_copy)
