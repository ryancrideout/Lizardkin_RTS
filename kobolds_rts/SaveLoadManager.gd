extends Node

const save_location = "user://SaveFile.json"

var contents_to_save: Dictionary = {
	"TileMapLocation": "",
	"Units": [],
	"Players": [],
	"ScoreManagers": [],
	"GameManager": {}, 
}

var unit_data: Dictionary = {
	"unit_file_location": null,
	"unit_owner_id": 0,
	"unit_color": "",
	"valid_commanders": [],
	"selected": false,
	"movement_target": null,
	"previous_movement_target": null,
	# "movement_group": [],
	"attack_target": null,
	"last_attacker_team": null,
	"bounty_claimed": false,
	"possible_targets": null,
	"active_commander": null,
	"current_health": 0,
	"state": null,
	"current_command": [],
	"command_name_list": [],
	"command_position_list": [],
	"position": Vector2.ZERO,
}

var player_data: Dictionary = {
	"player_id": 0,
	"player_color": "",
	"network_id": 0,
	"team": 0,
	"camera_position": Vector2.ZERO,
	# I don't think we need to save selected or weakref_selected,
	# But we do need to make sure they're initialized when units are loaded.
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
		# Save data looks something like this.
		"""
		{ 
			"TileMapLocation": "res://maps/SingleplayerTestMap/SingleplayerTestMapTileMap.tscn", 
			"Units": [], 
			"Players": [
				{ 
					"player_id": 0, 
					"player_color": "orange", 
					"network_id": 1, 
					"team": 0, 
					"camera_position": (240.0, 135.0)
				},
				...
			], 
			"ScoreManagers": [], 
			"GameManager": { 
				"game_type": "single_player", 
				"Players": [
					{ 
						"name": "Default Player", 
						"id": 1, 
						"player_id": 0, 
						"color": <null>,
				 		"team": 0 
					}
					...
				], 
				"Teams": [
					{
						"team_id": 0,
						"score_manager": <null>
						"score_data: {
							"combo_time_left": 0.0,
							"score": 0,
							"combo": 0,
							"team": 0,
						}
					}
					...
				] 
			} 
		"""
		var BaseMapScene = preload("res://maps/templates/BaseMap.tscn")
		var base_map = BaseMapScene.instantiate()
		GameManager.is_loaded_game = true
		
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
			base_map.add_child(player_object)
			
		## Instantiate the units
		#for unit in save_data.Units:
			#var UnitScene = load(unit.unit_file_location)
			#var unit_object = UnitScene.instantiate()
			#unit_object.load_data(unit)
			#base_map.add_child(unit_object)
			
		# Add the base_map to the root current scene and make it the default one.
		var present_scene = get_tree().current_scene
		get_tree().root.add_child(base_map)
		get_tree().set_current_scene(base_map)
		
		# Instantiate the units
		for unit in save_data.Units:
			var UnitScene = load(unit.unit_file_location)
			var unit_object = UnitScene.instantiate()
			base_map.add_child(unit_object)
			unit_object.load_data(unit)
			

		# Get rid of the previous scene.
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
		
	for team_id in GameManager.Teams.keys():
		var team_data_copy = team_data.duplicate()
		team_data_copy.team_id = team_id

		var score_manager_object = GameManager.Teams[team_id].score_manager
		team_data_copy.score_data.combo_time_left = score_manager_object.get_combo_time_left()
		team_data_copy.score_data.score = score_manager_object.score
		team_data_copy.score_data.combo = score_manager_object.combo
		team_data_copy.score_data.team = score_manager_object.team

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
	
func save_unit_data(unit):
	var unit_data_copy = unit_data.duplicate()
	
	unit_data_copy.unit_file_location = unit.scene_file_path
	unit_data_copy.position = unit.position
	unit_data_copy.unit_owner_id = unit.unit_owner_id
	unit_data_copy.unit_color = unit.unit_color
	unit_data_copy.valid_commanders = unit.valid_commanders
	unit_data_copy.selected = unit.selected
	unit_data_copy.movement_target = unit.movement_target
	unit_data_copy.previous_movement_target = unit.previous_movement_target
	# Movement group will have to be changed, not sure how to handle that.
	# Maybe we recalculate it somehow... and we do need it.
	"""
	[<EncodedObjectAsID#-9223371978218404029>, <EncodedObjectAsID#-9223371978201626815>, <EncodedObjectAsID#-9223371978184850022>, <EncodedObjectAsID#-9223371978168072810>, <EncodedObjectAsID#-9223371978151295596>]
	"""
	# unit_data_copy.movement_group = unit.movement_group
	unit_data_copy.attack_target = unit.attack_target
	unit_data_copy.last_attacker_team = unit.last_attacker_team
	unit_data_copy.bounty_claimed = unit.bounty_claimed
	unit_data_copy.possible_targets = unit.possible_targets
	if unit.active_commander != null:
		unit_data_copy.active_commander = unit.active_commander.player_id
	else:
		unit_data_copy.active_commander = null
	
	unit_data_copy.current_health = unit.health_component.value
	
	unit_data_copy.state = unit.state_machine.state
	unit_data_copy.current_command = unit.state_machine.current_command
	unit_data_copy.command_name_list = unit.state_machine.command_name_list
	unit_data_copy.command_position_list = unit.state_machine.command_position_list
	
	contents_to_save.Units.append(unit_data_copy)
