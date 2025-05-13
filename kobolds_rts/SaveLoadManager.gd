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
	
	# Make duplicates of the data parameters
	
func load_game():
	if FileAccess.file_exists(save_location):
		var file = FileAccess.open(save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()
		
		var save_data = data.duplicate()
		# print(save_data.TileMap) # This works!!
		print(save_data) # This works!!

func save_tilemap_location(tilemap_location: String):
	contents_to_save.TileMapLocation = tilemap_location
	
func save_game_manager_data():
	# GameManager data is global, so we can just save the information here.
	game_manager_data.game_type = GameManager.game_type
	
	# Save Player data in Game Manager
	for player_id in GameManager.Players.keys():
		var game_manager_player_data = GameManager.Players[player_id].duplicate()
		game_manager_data.Players.append(game_manager_player_data)

	contents_to_save.GameManager = game_manager_data
	
	# TODO: Save Team Data... which somehow means keeping track of
	#       Score Manager data as well.
