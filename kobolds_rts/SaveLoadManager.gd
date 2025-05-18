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

var team_data: Dictionary = {
	"team_id": 0,
	"score_data": {
		"combo_time_left": 0.0,
		"score": 0,
		"combo": 0,
		"team": 0,
	}

	# var score = 0
	# var combo = 0
	# var team = 0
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
			"Teams": [
				{
					"team_id": 0,
					"score_data: {
						"combo_time_left": 0.0,
						"score": 0,
						"combo": 0,
						"team": 0,
					}
				}
			] } 
		}
		"""
		# TODO: Put this into a function?
		# Initialize the Base Map, we'll use this a foundation.
		
		var BaseMapScene = preload("res://maps/templates/BaseMap.tscn")
		var base_map = BaseMapScene.instantiate()
		base_map.is_loaded_game = true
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
		
		var PlayerScene = preload("res://src/player/Player.tscn")
		for player in save_data.Players:
			var player_object = PlayerScene.instantiate()
			player_object.load_data(player)
			# We also need to set the score data for each player... 
			# Ohhh jesus.
			
			# Set player data. player_object.load_data()
			# Maybe try adding the players later?
			base_map.add_child(player_object)
			
		# Add the base_map to the root current scene or whatever
		# and make it the default one.
		var present_scene = get_tree().current_scene
		get_tree().root.add_child(base_map)
		get_tree().set_current_scene(base_map)

		present_scene.queue_free()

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
		
	# I actually don't think we need the team information, we just need the number of 
	# Teams, all of the other information can be derived by other sources.
	for team_id in GameManager.Teams.keys():
		var team_data_copy = team_data.duplicate()
		team_data_copy.team_id = team_id
		# game_manager_data_copy.Teams.append(team_id)
		# Need to record the Score Manager Data here.
		var score_manager_object = GameManager.Teams[team_id].score_manager
		# save_score_manager_data(score_manager_object)
		#var score_manager_data_copy = score_manager_data.duplicate()
		#
		team_data_copy.score_data.combo_time_left = score_manager_object.get_combo_time_left()
		team_data_copy.score_data.score = score_manager_object.score
		team_data_copy.score_data.combo = score_manager_object.combo
		team_data_copy.score_data.team = score_manager_object.team
		#
		#contents_to_save.ScoreManagers.append(score_manager_data_copy)
		game_manager_data_copy.Teams.append(team_data_copy)

	contents_to_save.GameManager = game_manager_data_copy

func save_player_data(player):
	var player_data_copy = player_data.duplicate()
	
	player_data_copy.player_id = player.player_id
	player_data_copy.player_color = player.player_color
	player_data_copy.network_id = player.network_id
	player_data_copy.team = player.team
	player_data_copy.camera_position = player.camera.position

	contents_to_save.Players.append(player_data_copy)
