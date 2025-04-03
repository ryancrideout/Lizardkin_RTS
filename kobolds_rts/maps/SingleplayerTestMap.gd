extends Node2D

@export var PlayerScene : PackedScene

var player_map = {}

func _ready():
	var index = 0
	# print(GameManager.Players)
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		current_player.player_id = index
		add_child(current_player)
		player_map[index] = current_player
		#for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
			#if spawn.name == str(index):
				## I think we're going to have to modify the camera controls.
				#current_player.global_position = spawn.global_position
		index += 1

	# Hacky solution to get this to work, I need to rethink this whole
	# architecture.
	for child in get_children():
		if is_instance_of(child, Unit):
			if player_map.has(child.unit_owner_id):
				child.set_unit_owner(player_map[child.unit_owner_id])
				# This is very bad, the state machine shouldn't have a camera.
				child.state_machine.camera = player_map[child.unit_owner_id].camera
