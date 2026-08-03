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
	"player_id": 0,
	"valid_commanders": [],
	"selected": false,
	"movement_target": null,
	"previous_movement_target": null,
	# "attack_target_position": null,
	"attack_target_index": null,
	"last_attacker_team": null,
	"bounty_claimed": false,
	# "possible_targets": null,
	"possible_target_indices": null,
	"active_commander": null,
	"current_health": 0,
	"state": null,
	"active_command_type": null,
	"active_command": null,
	"command_queue": [],
	"position": Vector2.ZERO,
}

var player_data: Dictionary = {
	"player_id": 0,
	"player_color": "",
	"network_id": 0,
	"team": 0,
	"camera_position": Vector2.ZERO,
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
	},
	"explored_cells": {},
}

func save_game():
	var file =  FileAccess.open(save_location, FileAccess.WRITE)
	file.store_var(contents_to_save.duplicate())
	file.close()
	
	# Clear the contents after we saved the game, so we can save again!
	_clear_contents_to_save()

func has_save() -> bool:
	return FileAccess.file_exists(save_location)
	
func load_game():
	if FileAccess.file_exists(save_location):
		var file = FileAccess.open(save_location, FileAccess.READ)
		var data = file.get_var()
		file.close()
		
		var save_data = data.duplicate()

		var BaseMapScene = preload("res://maps/templates/BaseMap.tscn")
		var base_map = BaseMapScene.instantiate()
		base_map.name = "Game"
		base_map.add_to_group("Game")
		GameManager.is_loaded_game = true
		
		# Add the tile map to the base map.
		var TileMapScene = load(save_data.TileMapLocation)
		var tile_map = TileMapScene.instantiate()
		tile_map.add_to_group("TileMap")
		base_map.add_child(tile_map)

		# Set Game Manager Information - first we clear it.
		GameManager.clear_data()
		GameManager.load_data(save_data.GameManager)
		
		var PlayerScene = preload("res://src/player/Player.tscn")
		for player in save_data.Players:
			var player_object = PlayerScene.instantiate()
			player_object.add_to_group("Player")
			player_object.load_data(player)
			base_map.add_child(player_object)
			
		# Add the base_map to the root current scene and make it the default one.
		var present_scene = get_tree().current_scene
		get_tree().root.add_child(base_map)
		get_tree().set_current_scene(base_map)
		
		'''
			# Instantiate the units
		var unit_parameters = {}
		for unit in save_data.Units:
			var UnitScene = load(unit.unit_file_location)
			var unit_object = UnitScene.instantiate()
			unit_object.add_to_group("Unit")
			unit_object.set_position(unit.position)
			unit_object.set_load_state(unit.state)
			base_map.add_child(unit_object)
			unit_object.load_movement_target(unit.movement_target)
			unit_object.load_data(unit)
			# Prep variables to set unit attackers
			# Need to include "possible_targets"
			unit_parameters[unit.position] = {
				"attackers" = [],
				"unit_object" = unit_object,
				"possible_targets" = unit.possible_targets,
			}
		
		# Set the attackers for the units
		for unit in save_data.Units:
			if unit.attack_target_position != null:
				var attacking_unit = unit_parameters[unit.position].unit_object
				unit_parameters[unit.attack_target_position].attackers.append(attacking_unit)
		
		# Set the attack_target parameter and possible_targets for units
		for key in unit_parameters.keys():
			var parameters = unit_parameters[key]
			var unit_instance = parameters.unit_object
			for attacker in parameters.attackers:
				attacker.set_attack_target(unit_instance)
			# Add the units in the possible targets
			for target_position in parameters.possible_targets:
				unit_instance.possible_targets.append(unit_parameters[target_position].unit_object)
		
		base_map.instantiate_units()
		'''
		
		# Instantiate the units
		var unit_parameters = {}
		for i in save_data.Units.size():
			var unit = save_data.Units[i]
			var UnitScene = load(unit.unit_file_location)
			var unit_object = UnitScene.instantiate()
			unit_object.add_to_group("Unit")
			unit_object.set_position(unit.position)
			unit_object.set_load_state(unit.state)
			base_map.add_child(unit_object)
			unit_object.load_movement_target(unit.movement_target)
			unit_object.load_data(unit)
			# Prep variables to set unit attackers. Keyed by save-time index
			unit_parameters[i] = {
				"attackers" = [],
				"unit_object" = unit_object,
				"possible_target_indices" = unit.possible_target_indices,
			}
		
		# Set the attackers for the units
		for i in save_data.Units.size():
			var unit = save_data.Units[i]
			if unit.attack_target_index != null:
				var attacking_unit = unit_parameters[i].unit_object
				unit_parameters[unit.attack_target_index].attackers.append(attacking_unit)
		
		# Set the attack_target parameter and possible_targets for units
		for key in unit_parameters.keys():
			var parameters = unit_parameters[key]
			var unit_instance = parameters.unit_object
			for attacker in parameters.attackers:
				attacker.set_attack_target(unit_instance)
			# Add the units in the possible targets
			for target_index in parameters.possible_target_indices:
				unit_instance.possible_targets.append(unit_parameters[target_index].unit_object)
		
		base_map.instantiate_units()
		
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
		var team_data_copy = team_data.duplicate(true)
		team_data_copy.team_id = team_id

		var score_manager_object = GameManager.Teams[team_id].score_manager
		team_data_copy.score_data.combo_time_left = score_manager_object.get_combo_time_left()
		team_data_copy.score_data.score = score_manager_object.score
		team_data_copy.score_data.combo = score_manager_object.combo
		team_data_copy.score_data.team = score_manager_object.team
		
		for player in GameManager.Teams[team_id].players:
			if is_instance_valid(player):
				team_data_copy.explored_cells = player.fog_of_war.explored_cells.duplicate()
				break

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
	
#func save_unit_data(unit):
	#var unit_data_copy = unit_data.duplicate()
	#unit_data_copy.possible_targets = []
	#
	#unit_data_copy.unit_file_location = unit.scene_file_path
	#unit_data_copy.position = unit.position
	#unit_data_copy.player_id = unit.player_id
	#unit_data_copy.valid_commanders = unit.valid_commanders
	#unit_data_copy.selected = unit.selected
	#unit_data_copy.movement_target = unit.movement_target
	#unit_data_copy.previous_movement_target = unit.previous_movement_target
	#unit_data_copy.last_attacker_team = unit.last_attacker_team
	#unit_data_copy.bounty_claimed = unit.bounty_claimed
	## Note for attack_target and possible_targets, because they reference other units,
	## we have to save the positions and then use those as identifiers thanks to how
	## Godot handles saving and loading.
	#if unit.attack_target:
		#unit_data_copy.attack_target_position = unit.attack_target.get_ref().position
	#else:
		#unit_data_copy.attack_target_position = null
	#for target in unit.possible_targets:
		#if is_instance_valid(target):
			#unit_data_copy.possible_targets.append(target.position)
#
	#if unit.active_commander != null:
		#unit_data_copy.active_commander = unit.active_commander.player_id
	#else:
		#unit_data_copy.active_commander = null
	#
	#unit_data_copy.current_health = unit.health_component.value
	#unit_data_copy.state = unit.state_machine.state
	#unit_data_copy.active_command_type = unit.state_machine.active_command_type
#
	#if unit.state_machine.active_command != null:
		#unit_data_copy.active_command = unit.state_machine.active_command
	#else:
		#unit_data_copy.active_command = null
#
	#for command_dict in unit.state_machine.command_queue:
		#unit_data_copy.command_queue.append(command_dict)
	#
	#contents_to_save.Units.append(unit_data_copy)
	
func save_units(units: Array) -> void:
	# Pass 1: assign every unit a stable index (its position in this save's Units list)
	# before resolving any cross-references, so attack_target/possible_targets can look
	# up an index regardless of which unit gets processed first.
	var index_by_instance_id: Dictionary = {}
	for i in units.size():
		index_by_instance_id[units[i].get_instance_id()] = i
		
	for unit in units:
		var unit_data_copy = unit_data.duplicate()
		unit_data_copy.possible_target_indices = []
	
		unit_data_copy.unit_file_location = unit.scene_file_path
		unit_data_copy.position = unit.position
		unit_data_copy.player_id = unit.player_id
		unit_data_copy.valid_commanders = unit.valid_commanders
		unit_data_copy.selected = unit.selected
		unit_data_copy.movement_target = unit.movement_target
		unit_data_copy.previous_movement_target = unit.previous_movement_target
		unit_data_copy.last_attacker_team = unit.last_attacker_team
		unit_data_copy.bounty_claimed = unit.bounty_claimed
		# Note for attack_target and possible_targets, because they reference other units,
		# we have to save the positions and then use those as identifiers thanks to how
		# Godot handles saving and loading.
		if unit.attack_target and is_instance_valid(unit.attack_target.get_ref()):
			unit_data_copy.attack_target_index = index_by_instance_id[unit.attack_target.get_ref().get_instance_id()]
		else:
			unit_data_copy.attack_target_index = null
			
		for target in unit.possible_targets:
			if is_instance_valid(target):
				unit_data_copy.possible_target_indices.append(index_by_instance_id[target.get_instance_id()])

		if unit.active_commander != null:
			unit_data_copy.active_commander = unit.active_commander.player_id
		else:
			unit_data_copy.active_commander = null
	
		unit_data_copy.current_health = unit.health_component.value
		unit_data_copy.state = unit.state_machine.state
		unit_data_copy.active_command_type = unit.state_machine.active_command_type

		if unit.state_machine.active_command != null:
			unit_data_copy.active_command = unit.state_machine.active_command
		else:
			unit_data_copy.active_command = null

		for command_dict in unit.state_machine.command_queue:
			unit_data_copy.command_queue.append(command_dict)
	
		contents_to_save.Units.append(unit_data_copy)
