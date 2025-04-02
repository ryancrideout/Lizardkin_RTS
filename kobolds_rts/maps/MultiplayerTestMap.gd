extends Node2D

@export var PlayerScene : PackedScene

func _ready():
	var index = 0
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		current_player.player_id = index
		add_child(current_player)
		for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
			if spawn.name == str(index):
				# I think we're going to have to modify the camera controls.
				current_player.global_position = spawn.global_position
		index += 1
