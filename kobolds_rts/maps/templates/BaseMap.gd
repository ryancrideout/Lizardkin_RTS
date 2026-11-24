extends Node

class_name BaseMap

@export var PlayerScene : PackedScene

var player_map = {}

func _ready():
	# Pause the game while we load everything.
	get_tree().paused = true
	_enable_y_sort()
	if GameManager.is_loaded_game:
		_instantiate_data_from_load()
	else:
		_instantiate_players()

	# Start going though all of the child nodes that exist on the map.
	for child in get_children():
		if is_instance_of(child, Unit):
			set_unit_owner(child)
			_set_unit_selection(child)
			
		if child.is_in_group("TileMap"):
			_set_map_dimensions(child)
			
	_set_movement_groups()

	# After we've looked at all of the children nodes, we can initalize the player cameras.
	_initialize_player_cameras()
	# After everything else has been loaded, resume all timers.
	if GameManager.is_loaded_game:
		GameManager.resume_all_combo_timers()
	# Resume the game
	get_tree().paused = false

func _instantiate_players():
	GameManager.reset_teams()
	var index = 0
	# If we have no PackedScene, load the scene manually.
	if PlayerScene == null:
		PlayerScene = preload("res://src/player/Player.tscn")
		
	# Map each player's chosen/assigned team value (skirmish: TeamOptionButton
	# selection; multiplayer: join-order team) to a compact 0..n-1 team index,
	# since GameManager.Teams is keyed sequentially by instantiate_teams().
	var team_index_by_team_value = {}
	for player_id in GameManager.Players:
		var team_value = GameManager.Players[player_id].team
		if not team_index_by_team_value.has(team_value):
			team_index_by_team_value[team_value] = team_index_by_team_value.size()
	GameManager.instantiate_teams(team_index_by_team_value.size())
		
	for player_id in GameManager.Players:
		var current_player = PlayerScene.instantiate()
		var team_index = team_index_by_team_value[GameManager.Players[player_id].team]
		current_player.player_id = index
		current_player.team = team_index
		current_player.player_color = GameManager.Players[player_id].color
		GameManager.Players[player_id].team = team_index
		GameManager.Players[player_id].player_id = index
		GameManager.Teams[team_index].players.append(current_player)
		current_player.network_id = GameManager.Players[player_id].id
		add_child(current_player)
		player_map[index] = current_player
		#for spawn in get_tree().get_nodes_in_group("PlayerSpawnPoint"):
			#if spawn.name == str(index):
				## I think we're going to have to modify the camera controls.
				## Current spawn implementation breaks camera, we might want to revisit this.
				#current_player.global_position = spawn.global_position
		index += 1

# This should only be called when we load a game.
func instantiate_units():
	for child in get_children():
		if is_instance_of(child, Unit):
			set_unit_owner(child)
			_set_unit_selection(child)
	# _ready() already called this, but on a load the units didn't exist yet.
	_set_movement_groups()

func _instantiate_data_from_load():
	# Go through children nodes and add the Players to the Teams and player map.
	var children_nodes = get_children()
	for child in children_nodes:
		if child.is_in_group("Player"):
			GameManager.Teams[child.team].players.append(child)
			player_map[child.player_id] = child
	
	var ScoreManagerScene = preload("res://src/score_manager/ScoreManager.tscn")
	
	# Instantiate Score Managers
	for team_id in GameManager.Teams:
		var team_data = GameManager.Teams[team_id]
		var score_data = team_data.score_data
		var score_manager = ScoreManagerScene.instantiate()
		get_tree().root.add_child(score_manager)
		score_manager.load_data(score_data)
		GameManager.Teams[team_id].score_manager = score_manager
		
		# Also for each player, set the score data for the score HUD.
		for player in team_data.players:
			if is_instance_valid(player):
				player.score_hud.load_data(score_data)

func _initialize_player_cameras():
	for player_id in player_map:
		player_map[player_id].camera.set_camera_parameters()
		player_map[player_id].command_card_ui.minimap_panel.recalculate_draw_rect()
		player_map[player_id].command_card_ui.minimap_panel.set_camera(player_map[player_id].camera)
		var team = player_map[player_id].team
		var saved_explored_cells = GameManager.Teams[team].get("explored_cells", {})
		player_map[player_id].fog_of_war.initialize(team, saved_explored_cells)
		player_map[player_id].command_card_ui.minimap_panel.set_fog_of_war(player_map[player_id].fog_of_war)

func set_unit_owner(unit: Unit):
	if player_map.has(unit.player_id):
		var player = player_map[unit.player_id]
		unit.set_unit_owner(player)
		unit.add_valid_commander(unit.player_id)

func _set_unit_selection(unit: Unit):
	# There should be no way to be selected and not have an active commander.
	if unit.active_commander != null:
		# At this point, "unit.active_commander" should be an ID value.
		var commander = player_map[unit.active_commander]
		unit.active_commander = commander
		if unit.selected == true:
			unit.select()
			commander.selected.append(unit)
			commander.weakref_selected.append(weakref(unit))
			if not unit.state_machine.unit_died.is_connected(commander._on_unit_died):
				unit.state_machine.unit_died.connect(commander._on_unit_died)

func _set_movement_groups():
	for player_id in player_map:
		for unit in player_map[player_id].weakref_selected:
			if unit.get_ref():
				unit.get_ref().movement_group = player_map[player_id].get_movement_group()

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
