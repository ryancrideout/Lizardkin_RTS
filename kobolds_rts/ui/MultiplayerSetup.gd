extends Control

@export var ip_address = "127.0.0.1"
@export var port = 8910
@onready var color_dropdown = $MainMarginContainer/MainVBoxContainer/ColorPickerDropdown
var peer

func _ready():
	multiplayer.peer_connected.connect(peer_connected)
	multiplayer.peer_disconnected.connect(peer_disconnected)
	multiplayer.connected_to_server.connect(connected_to_server)
	multiplayer.connection_failed.connect(connection_failed)

# This gets called on the server and clients
func peer_connected(id):
	print("Player connected, my lord! ID - " + str(id))
	
# This gets called on the server and clients
func peer_disconnected(id):
	print("Player has disconnected. ID - " + str(id))
	
# Called only from clients
func connected_to_server():
	print("Connected to server, my lord!")
	# Could put the name here. And then do the colors.
	# send_player_information.rpc_id(1, "Name_Name", multiplayer.get_unique_id(), color_dropdown.get_selected_color_id())
	
# Called only from clients
func connection_failed():
	print("FAILED to connect!")
	
#@rpc("any_peer", "reliable")
#func send_player_information(player_name: String, id: int, color: String):
	#if !GameManager.Players.has(id):
		## This needs to be changed, but this has HUGE potential.
		#GameManager.Players[id] = {
			#"name": player_name,
			#"id": id,
			#"player_id": 0,
			#"color": color,
			#"team": GameManager.Players.size(),
		#}
		#
	#if multiplayer.is_server():
		#for player_id in GameManager.Players:
			#send_player_information.rpc(GameManager.Players[player_id].name, player_id, GameManager.Players[player_id].color)

## "authority" means that only the authority can call it?
#@rpc("any_peer", "call_local", "reliable")
#func start_game():
	## Set the game type
	#GameManager.set_game_type(GameManager.MULTI_PLAYER)
	#GameManager.is_loaded_game = false
	#GameManager.current_map_scene_path = "res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn"
##
	#var scene = load("res://maps/MultiplayerTestMap/MultiplayerTestMap.tscn").instantiate()
	#get_tree().root.add_child(scene)
	#get_tree().set_current_scene(scene)
	#self.hide()

func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/TitleScreen.tscn")

func _on_start_game_pressed() -> void:
	# rpc calls it for everyone, rpc_id calls it for one person.
	# rpc_id(1) is the host, for example
	# start_game.rpc()
	pass

func _on_host_game_pressed() -> void:
	peer = ENetMultiplayerPeer.new()
	# Set the port, plus the maximum number of clients - maybe do 8 at some point?
	var error = peer.create_server(port, 4)
	if error != OK:
		print("cannot host: " + error)
		return
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	
	multiplayer.set_multiplayer_peer(peer)
	print("Waiting For Players!")
	# send_player_information("HostMasterDarius", multiplayer.get_unique_id(), color_dropdown.get_selected_color_id())

func _on_join_game_pressed() -> void:
	peer = ENetMultiplayerPeer.new()
	peer.create_client(ip_address, port)
	# Might be interested in COMPRESS_NONE or maybe COMPRESS_ZLIB
	peer.get_host().compress(ENetConnection.COMPRESS_RANGE_CODER)
	
	multiplayer.set_multiplayer_peer(peer)
	print("Joined Game!")
