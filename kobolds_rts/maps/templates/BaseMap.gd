extends Node

class_name BaseMap

@export var PlayerScene : PackedScene

var player_map = {}
var is_loaded_game = false

func _ready():
	# Do we need some logic to say whether or not we're loading from a save file?
	# Because if we load from a save file, we're going to be instantiating things
	# separately. 
	_enable_y_sort()
	if is_loaded_game:
		_instantiate_data_from_load()
	else:
		_instantiate_players()

	# Start going though all of the child nodes that exist on the map.
	for child in get_children():
		if is_instance_of(child, Unit):
			_set_unit_parameters(child)
			
		if child.is_in_group("TileMap"):
			_set_map_dimensions(child)

	# After we've looked at all of the children nodes, we can initalize the player cameras.
	_initialize_player_cameras()
	# After everything else has been loaded, resume all timers.
	if is_loaded_game:
		GameManager.resume_all_combo_timers()

func _instantiate_players():
	var index = 0
	# If we have no PackedScene (due to loading), load the scene manually.
	if PlayerScene == null:
		PlayerScene = preload("res://src/player/Player.tscn")
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		current_player.player_id = index
		current_player.team = index
		# Todo - setup proper team management.
		GameManager.Players[player_id].team = index
		GameManager.Players[player_id].player_id = index
		GameManager.Teams[index].players.append(current_player)
		current_player.network_id = GameManager.Players[player_id].id
		add_child(current_player)
		player_map[index] = current_player
		#for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
			#if spawn.name == str(index):
				## I think we're going to have to modify the camera controls.
				## Current spawn implementation breaks camera, we might want to revisit this.
				#current_player.global_position = spawn.global_position
		index += 1

func _instantiate_data_from_load():
	# Don't need to instantiate players,
	# Need to set up Team Data, Get Score Manager working...
	# instantiate_teams_from_load?
	# Maybe pause the timer...
	# Instantiate a Score Manager, with the new values,
	# however pause the timer on start, and then start it
	# when it is all done.
	
	# Go through children nodes and add the Players
	var children_nodes = get_children()
	for child in children_nodes:
		if child.is_in_group("Player"):
			GameManager.Teams[child.team].players.append(child)
			player_map[child.player_id] = child
	
	var ScoreManagerScene = preload("res://src/score_manager/ScoreManager.tscn")
	
	# Instantiate Score Managers
	# print(GameManager.Teams)
	for team_id in GameManager.Teams:
		var team_data = GameManager.Teams[team_id]
		var score_data = team_data.score_data
		var score_manager = ScoreManagerScene.instantiate()
		get_tree().root.add_child(score_manager)
		# print(GameManager.Teams)
		score_manager.load_data(score_data)
		# get_tree().root.add_child(score_manager)
		GameManager.Teams[team_id].score_manager = score_manager
		
		# Also for each player, set the score data?
		for player in team_data.players:
			player.score_hud.load_data(score_data)
	
	# Team Data
	"""
	Teams[Teams.size()] = {
	"players": [],
	"score_manager": _instantiate_score_manager(Teams.size())
	}
	"""
	
	# What we currently have:
	"""
	Teams[team_id] = {
	"players": [],
	# We don't want to actually initialize the score_manager
	"score_manager": game_manager_save_data.Teams[team_id].score_data
	}
	"""
	
	# Data from load file
	"""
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
	"""
	pass

func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()

func _set_unit_parameters(unit: Unit):
	if player_map.has(unit.unit_owner_id):
		unit.set_unit_owner(player_map[unit.unit_owner_id])

func _set_map_dimensions(child: Node2D):
	# Get the children of the TileMap Node, we're looking for the TileMapLayer
	var temp_width = 0
	var temp_height = 0
	for tile_layer in child.get_children():
		var layer_size = tile_layer.get_used_rect().size
		if layer_size[0] > temp_width:
			temp_width = layer_size[0]
		if layer_size[1] > temp_height:
			temp_height = layer_size[1]
					
	GameManager.map_width = temp_width * 32
	GameManager.map_height = temp_height * 32

func _enable_y_sort():
	self.y_sort_enabled = true
