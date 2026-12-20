extends Node

class_name BaseMap

@export var PlayerScene : PackedScene

var player_map = {}      # player_id -> the Player node that owns that slot's units
var players: Array = []  # every Player node, one per peer (Archon partners share a player_id)
var _spawn_locations: Dictionary = {}   # id -> SpawnLocation
var _next_spawn_id := 0                 # host only; names are decided there

# Every peer, after a spawned group is in the tree. MatchController listens to count kills.
signal units_spawned(units: Array)

func _ready():
	# Pause the game while we load everything.
	get_tree().paused = true
	_enable_y_sort()
	if GameManager.is_loaded_game:
		_instantiate_data_from_load()
	else:
		_instantiate_players()
		_spawn_start_locations()

	# Start going though all of the child nodes that exist on the map.
	for child in get_children():
		if is_instance_of(child, Unit):
			_register_unit(child)
			
		if child.is_in_group("TileMap"):
			_set_map_dimensions(child)
	
	_collect_spawn_locations()	
	_set_movement_groups()

	# After we've looked at all of the children nodes, we can initalize the player cameras.
	_initialize_player_cameras()
	# After everything else has been loaded, resume all timers.
	if GameManager.is_loaded_game:
		GameManager.resume_all_combo_timers()
		
	if NetworkManager.is_online():
		# Stay paused until every peer has the map loaded.
		NetworkManager.report_map_loaded()
	else:
		get_tree().paused = false
	
	NetworkManager.peer_left.connect(_on_peer_left)
	# Tooling for monitoring desyncs.
	if NetworkManager.is_online() and OS.is_debug_build():
		var monitor = preload("res://src/globals/DesyncMonitor.gd").new()
		monitor.name = "DesyncMonitor"
		add_child(monitor)
		
	var map_info := _map_info()
	var match_controller = preload("res://src/globals/MatchController.gd").new()
	match_controller.name = "MatchController"
	match_controller.setup(map_info.time_limit_sec if map_info != null else 0)
	if map_info != null:
		match_controller.set_rules(map_info.neutral_kill_target, _win_condition(), map_info.score_attack)
	add_child(match_controller)
	for player in players:
		player.connect_match_controller(match_controller)
	GameManager.pvp_enabled = _pvp_enabled()

func _spawn_start_locations():
	var seen_slots := {}
	for child in get_children():           # scene order: same on every peer
		if child is not StartLocation:
			continue
		if seen_slots.has(child.slot):
			push_warning("Two start locations use slot %d: %s" % [child.slot, child.name])
		seen_slots[child.slot] = true
		if not player_map.has(child.slot):
			continue     # empty slot: spawn nothing (StarCraft melee behavior)
		for unit in child.build_units():
			add_child(unit)
		for player in players:
			if player.player_id == child.slot:
				player.starting_camera_position = child.position   # Archon: both partners get it
	# A player with no start location gets no army and a midpoint camera. Easy to miss.
	if not seen_slots.is_empty():
		for player_id in player_map:
			if not seen_slots.has(player_id):
				push_warning("No start location for slot %d" % player_id)

func _instantiate_players():
	GameManager.reset_teams()
	# If we have no PackedScene, load the scene manually.
	if PlayerScene == null:
		PlayerScene = preload("res://src/player/Player.tscn")

	# Map each player's chosen/assigned team value to a compact 0..n-1 team index,
	# since GameManager.Teams is keyed sequentially by instantiate_teams().
	# Sorted keys, so every peer walks the players in the same order.
	var keys = GameManager.Players.keys()
	keys.sort()
	var team_index_by_team_value = {}
	for key in keys:
		var team_value = GameManager.Players[key].team
		if not team_index_by_team_value.has(team_value):
			team_index_by_team_value[team_value] = team_index_by_team_value.size()
	GameManager.instantiate_teams(team_index_by_team_value.size())

	for key in keys:
		var info = GameManager.Players[key]
		var current_player = PlayerScene.instantiate()
		var team_index = team_index_by_team_value[info.team]
		current_player.name = "Player_%d" % info.id
		current_player.player_id = info.player_id  # host-assigned in MP, 0 in SP
		current_player.team = team_index
		current_player.player_color = info.color
		current_player.network_id = info.id
		info.team = team_index
		GameManager.Teams[team_index].players.append(current_player)
		add_child(current_player)
		players.append(current_player)
		# Archon: the first controller of a slot owns its units. The partner shares
		# the same player_id, team and color, so either one would do.
		if not player_map.has(info.player_id):
			player_map[info.player_id] = current_player

# This should only be called when we load a game.
func instantiate_units():
	for child in get_children():
		if is_instance_of(child, Unit):
			_register_unit(child)
	# _ready() already called this, but on a load the units didn't exist yet.
	_set_movement_groups()

func _instantiate_data_from_load():
	# Go through children nodes and add the Players to the Teams and player map.
	var children_nodes = get_children()
	for child in children_nodes:
		if child.is_in_group("Player"):
			GameManager.Teams[child.team].players.append(child)
			player_map[child.player_id] = child
			players.append(child)
	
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
	for player in players:
		player.camera.set_camera_parameters()
		player.command_card_ui.minimap_panel.recalculate_draw_rect()
		player.command_card_ui.minimap_panel.set_camera(player.camera)
		var saved_explored_cells = GameManager.Teams[player.team].get("explored_cells", {})
		player.fog_of_war.initialize(player.team, saved_explored_cells)
		player.command_card_ui.minimap_panel.set_fog_of_war(player.fog_of_war)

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
			commander.player_selection.add(unit)

func _set_movement_groups():
	for player_id in player_map:
		var group = player_map[player_id].player_selection.get_movement_group()
		for unit in player_map[player_id].player_selection.units:
			if is_instance_valid(unit):
				unit.movement_group = group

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

func _on_peer_left(network_id: int) -> void:
	# Host decides, every peer applies, same as deaths.
	if multiplayer.is_server():
		_apply_peer_left.rpc(network_id)

@rpc("authority", "call_local", "reliable")
func _apply_peer_left(network_id: int) -> void:
	var leaving_player_id := -1
	for player in players:
		if player.network_id == network_id:
			leaving_player_id = player.player_id
	if leaving_player_id == -1:
		return
	# Archon: if a partner is still here, they keep playing the slot as normal.
	if _has_connected_controller(leaving_player_id, network_id):
		return
	var stop := Command.new(Command.Type.STOP, Vector2.ZERO, Time.get_ticks_msec()).to_dict()
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit) and unit.player_id == leaving_player_id and not unit.is_dying():
			unit.state_machine.process_command(stop, false)
	# TODO: show "<name> left the game" on each local Player's CanvasLayer (a Label + Timer is plenty).

# True if another Player node for this slot belongs to a peer that's still connected.
func _has_connected_controller(player_id: int, except_network_id: int) -> bool:
	var connected := multiplayer.get_peers()
	connected.append(multiplayer.get_unique_id())
	for player in players:
		if player.player_id == player_id and player.network_id != except_network_id \
				and connected.has(player.network_id):
			return true
	return false

func _map_info() -> MapInfo:
	return MapRegistry.get_map_by_scene_path(GameManager.current_map_scene_path)

func _win_condition() -> int:
	if GameManager.get_game_type() != GameManager.MULTI_PLAYER:
		return MatchController.WinCondition.ANNIHILATION
	return NetworkManager.match_settings.get("win_condition", MatchController.WinCondition.ANNIHILATION)

# Everything a unit needs from the map once it's in the tree.
func _register_unit(unit: Unit) -> void:
	set_unit_owner(unit)
	_set_unit_selection(unit)
	if unit.rescuable:
		unit.make_rescuable_look()  

func _collect_spawn_locations() -> void:
	# Children are ready before their parent, so every SpawnLocation is in the group by now.
	for location in get_tree().get_nodes_in_group("SpawnLocation"):
		if _spawn_locations.has(location.id):
			push_warning("Two spawn locations use id %d: %s" % [location.id, location.name])
		_spawn_locations[location.id] = location

func get_spawn_location(id: int) -> SpawnLocation:
	return _spawn_locations.get(id)

# Host only. Decides the names, then every peer builds the same units (spawn_units).
# units: { PackedScene: count }, walked in insertion order, which is the same everywhere.
# positions: one per unit, in that same order.
# order: a Command dictionary every unit starts with, or {} to stand still.
# Returns the new units' names, so the caller can give them orders later.
func spawn_group(units: Dictionary, positions: Array[Vector2], player_id: int, order: Dictionary = {}, rescuable := false) -> Array[String]:
	var scene_paths: Array[String] = []
	for scene in units:
		for n in units[scene]:
			scene_paths.append(scene.resource_path)
	if scene_paths.size() != positions.size():
		push_error("spawn_group: %d units but %d positions" % [scene_paths.size(), positions.size()])
		return []
	var names: Array[String] = []
	for i in scene_paths.size():
		_next_spawn_id += 1
		names.append("Spawn_%d" % _next_spawn_id)
	spawn_units.rpc(scene_paths, names, positions, player_id, order, rescuable)
	return names

@rpc("authority", "call_local", "reliable")
func spawn_units(scene_paths: Array, names: Array, positions: Array, player_id: int, order: Dictionary, rescuable: bool) -> void:
	var units: Array = []
	for i in scene_paths.size():
		# The wave resources hold these scenes, so load() is a cache hit on every peer.
		var unit: Unit = load(scene_paths[i]).instantiate()
		unit.name = names[i]
		unit.player_id = player_id
		unit.rescuable = rescuable
		# Before add_child: Unit._ready() copies position into movement_target.
		unit.position = positions[i]
		add_child(unit)
		_register_unit(unit)
		# Fog shows it on its next update if this peer's team can see it. Until then,
		# hide anything that isn't ours, so it can't flash up inside the fog.
		if unit.unit_owner == null or unit.unit_owner.team != _local_team():
			unit.visible = false
		units.append(unit)
	if not order.is_empty():
		# The state machine sets IDLE with call_deferred() in its _ready(). Deferred calls
		# run in the order they were queued, so the order goes in after that, not under it.
		_give_order(units, order, true)
	units_spawned.emit(units)

# Host -> every peer. Orders for units no Player commands (neutrals). CommandIssuer can't
# do this: it needs a Player, and apply_command() checks valid_commanders.
@rpc("authority", "call_local", "reliable")
func order_units(unit_names: Array, command: Dictionary) -> void:
	var units: Array = []
	for unit_name in unit_names:
		var unit = get_node_or_null(NodePath(unit_name))
		if is_instance_valid(unit) and not unit.is_dying():
			units.append(unit)
	if not units.is_empty():
		_give_order(units, command, false)

# Same spreading as a player's order: one movement group, and an offset per unit from
# Utility.flock_movement(). It only depends on the unit list, so every peer gets the same.
func _give_order(units: Array, command: Dictionary, deferred: bool) -> void:
	var movement_group := {}
	for unit in units:
		movement_group[unit.get_instance_id()] = true
	var offsets = Utility.flock_movement(units, [])
	for i in units.size():
		var unit = units[i]
		unit.movement_group = movement_group
		var command_copy: Dictionary = command.duplicate()
		if command_copy.position != Vector2.ZERO:
			command_copy.position += offsets[i]
		if deferred:
			unit.state_machine.process_command.call_deferred(command_copy, false)
		else:
			unit.state_machine.process_command(command_copy, false)

func _local_team() -> int:
	for player in players:
		if player.is_local():
			return player.team
	return -1

# Host -> every peer. BountyDirector decides who got there first.
@rpc("authority", "call_local", "reliable")
func rescue_unit(unit_name: String, new_player_id: int) -> void:
	var unit = get_node_or_null(NodePath(unit_name))
	# Already rescued (two players in the same tick) or killed on the way: nothing to do.
	if not is_instance_valid(unit) or not unit.rescuable or unit.is_dying():
		return
	unit.rescuable = false
	unit.player_id = new_player_id
	set_unit_owner(unit)          # owner, player color, health bar border, command rights
	unit.visible = true           # fog only toggles other teams' units
	unit.flash_command_target(Unit.FOLLOW_FLASH_COLOR)

func _pvp_enabled() -> bool:
	var map_info := _map_info()
	# The checkbox is only offered on score-attack maps. Everywhere else players can always fight.
	if map_info == null or not map_info.score_attack:
		return true
	if GameManager.get_game_type() != GameManager.MULTI_PLAYER:
		return true
	return NetworkManager.match_settings.get("pvp_enabled", true)
