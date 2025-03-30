extends Control

@export var Address = "127.0.0.1"

func _ready():
	multiplayer.peer_connected.connect(peer_connected)
	multiplayer.peer_disconnected.connect(peer_disconnected)
	multiplayer.connected_to_server.connect(connected_to_server)
	multiplayer.connection_failed.connect(connection_failed)

# This gets called on the server and clients
func peer_connected(id):
	print("Player connected, my lord! ID - " + id)
	
# This gets called on the server and clients
func peer_disconnected(id):
	print("Player has disconnected. ID - " + id)
	
# Called only from clients
func connected_to_server():
	print("Connected to server, my lord!")
	
# Called only from clients
func connection_failed():
	print("FAILED to connect!")

func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_start_game_pressed() -> void:
	get_tree().change_scene_to_file("res://maps/Multiplayer_Test_Map.tscn")

func _on_host_game_pressed() -> void:
	pass # Replace with function body.

func _on_join_game_pressed() -> void:
	pass # Replace with function body.
