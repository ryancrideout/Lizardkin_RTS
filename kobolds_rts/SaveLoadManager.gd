extends Node

const save_location = "user://SaveFile.json"

var contents_to_save: Dictionary = {
	"TileMap": "String",
	"Units": [],
	"Players": [],
	"ScoreManagers": [],
	"GameManager": {}, # May not be necessary? We'll see.
}

var unit_data: Dictionary = {
	
}

var player_data: Dictionary = {
	
}

var game_manager_data: Dictionary = {
	
}

var score_manager_data: Dictionary = {
	
}

func save_game():
	var file =  FileAccess.open(save_location, FileAccess.WRITE)
	file.store_var(contents_to_save.duplicate())
	file.close()
	
func load_game():
	if FileAccess.file_exists(save_location):
		var file = FileAccess.open(save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()
		
		var save_data = data.duplicate()
		# print(save_data.TileMap) # This works!!
