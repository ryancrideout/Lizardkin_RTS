extends Node2D

@export var PlayerScene : PackedScene

var player_map = {}

func _ready():
	#
	#
	#
	# TODO: Break these out all into functions.
	# TODO: Make a Base Map and then have all of the othe rmaps inherit from it.
	#
	#
	#
	#
	var index = 0
	# print(GameManager.Players)
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		current_player.player_id = index
		add_child(current_player)
		player_map[index] = current_player
		for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
			if spawn.name == str(index):
				# I think we're going to have to modify the camera controls.
				current_player.global_position = spawn.global_position
		index += 1

	# Hacky solution to get this to work, I need to rethink this whole
	# architecture.
	for child in get_children():
		if is_instance_of(child, Unit):
			if player_map.has(child.unit_owner_id):
				child.set_unit_owner(player_map[child.unit_owner_id])
				# This is very bad, the state machine shouldn't have a camera.
				child.state_machine.camera = player_map[child.unit_owner_id].camera
		
		# This finds the map size, we're going to make this a universal function
		if is_instance_of(child, NavigationRegion2D):
			# Get the children of the NavigationRegion2D, we're looking for the TileMapLayer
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

	# Initialize the player cameras
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
