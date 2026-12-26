extends Node

@export var ScoreManagerScene = preload("res://src/score_manager/ScoreManager.tscn")

var Players = {}

# Width and Height are in pixels
var map_width
var map_height

# Team manager
var Teams = {
	# "players": [],
	# "score_manager": ScoreManager
}

# Menu related variables
const SINGLE_PLAYER = "single_player"
const MULTI_PLAYER = "multi_player"
# player_id for units that belong to no slot (Bounty's neutrals). Never a real slot,
# so BaseMap.set_unit_owner() never hands them to a player.
const NEUTRAL_PLAYER_ID := -1
# Default to Single Player unless otherwise specified.
var game_type = SINGLE_PLAYER
var is_loaded_game = false
var current_map_scene_path = ""
# False only in a Bounty Head-to-Head match with the lobby's PvP box unchecked.
# BaseMap sets it at the start of every match. Read by Unit.is_enemy_of() and
# CommandIssuer.click_target_type().
var pvp_enabled := true

# Matches VisionComponent.SCAN_INTERVAL: vision can't change faster than units rescan.
const TEAM_VISION_CACHE_MS := 200

# target instance id -> { team -> [is_visible: bool, checked_at_msec: int] }
# Host-only and local-only, so instance ids are fine as keys here.
var _team_vision_cache: Dictionary = {}

func instantiate_teams(number_of_teams):
	var index = 0
	while index < number_of_teams:
		Teams[Teams.size()] = {
			"players": [],
			"score_manager": _instantiate_score_manager(Teams.size())
		}
		index += 1
	
func _instantiate_score_manager(team_id):
	var score_manager = ScoreManagerScene.instantiate()
	score_manager.set_team(team_id)
	get_tree().root.add_child(score_manager)
	return score_manager

func set_game_type(string):
	match string:
		SINGLE_PLAYER:
			game_type = SINGLE_PLAYER
		MULTI_PLAYER:
			game_type = MULTI_PLAYER

func get_game_type() -> String:
	return game_type

@rpc("authority", "call_local", "reliable")
func sync_score_bounty(team_id, score_bounty):
	Teams[team_id].score_manager.add_bounty(score_bounty)
	# Need to update the player's HUD display as well.
	var players = Teams[team_id].players
	for player in players:
		if is_instance_valid(player):
			player.score_hud.add_bounty_to_actual_score(score_bounty)
			player.score_hud.increment_combo()

func reset_combo_timer_for_players(team_id):
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.reset_combo()
		
@rpc("authority", "call_local", "reliable")
func sync_combo_payout(team_id: int, combo_bonus: int, new_score: int) -> void:
	Teams[team_id].score_manager.apply_combo_payout(new_score)
	for player in Teams[team_id].players:
		if is_instance_valid(player):
			player.score_hud.set_actual_score(new_score)
			# combo_bonus is only for the "+370" popup; the score itself comes from new_score.
			player.score_hud.show_combo_payout(combo_bonus)
	reset_combo_timer_for_players(team_id)

func clear_data():
	# Clears the Game Manager data and sets the values to default
	Players = {}
	# Have to go through and "free" the Score Managers as they are an object
	for team_id in Teams:
		Teams[team_id].score_manager.queue_free()
	Teams = {}
	
	game_type = SINGLE_PLAYER

func load_data(game_manager_save_data: Dictionary):
	# This loads data from a save file and into the Game Manager.
	game_type = game_manager_save_data.game_type
	current_map_scene_path = game_manager_save_data.get("current_map_scene_path", current_map_scene_path)
	for player in game_manager_save_data.Players:
		Players[Players.size()] = player
	for team in game_manager_save_data.Teams:
		# var score_manager = ScoreManagerScene.instantiate()
		Teams[team.team_id] = {
			"players": [],
			# We don't want to actually initialize the score_manager
			"score_manager": null,
			"score_data": game_manager_save_data.Teams[team.team_id].score_data,
			"explored_cells": team.get("explored_cells", {}),
		}

# This is used in loading up a save game, we go through and resume the combo
# timers for the score managers and the player HUD displays.
func resume_all_combo_timers():
	for team_id in Teams:
		var player_list = Teams[team_id].players
		for player in player_list:
			player.score_hud.resume_combo_hud_timer()
		Teams[team_id].score_manager.resume_combo_timer()

func hide_player_score_huds():
	for team_key in Teams:
		for player in Teams[team_key].players:
			# Safety net in case we exit a game and then go to menus.
			if is_instance_valid(player):
				player.score_hud.visible = false

func reveal_player_score_huds():
	for team_key in Teams:
		for player in Teams[team_key].players:
			# Safety net in case we exit a game and then go to menus.
			if is_instance_valid(player):
				if player.score_hud.should_be_visible:
					player.score_hud.visible = true
					
func hide_player_command_card_uis():
	for team_key in Teams:
		for player in Teams[team_key].players:
			# Safety net in case we exit a game and then go to menus.
			if is_instance_valid(player):
				player.command_card_ui.visible = false

func reveal_player_command_card_uis():
	for team_key in Teams:
		for player in Teams[team_key].players:
			# Safety net in case we exit a game and then go to menus.
			if is_instance_valid(player):
				if player.command_card_ui.should_be_visible:
					player.command_card_ui.visible = true

func reset_teams():
	for team_id in Teams:
		if is_instance_valid(Teams[team_id].score_manager):
			Teams[team_id].score_manager.queue_free()
	Teams = {}

func is_visible_to_team(target: Node2D, team) -> bool:
	var now := Time.get_ticks_msec()
	var per_team: Dictionary = _team_vision_cache.get_or_add(target.get_instance_id(), {})
	var cached = per_team.get(team)
	if cached != null and now - cached[1] < TEAM_VISION_CACHE_MS:
		return cached[0]
	var is_visible := false
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not is_instance_valid(unit) or unit.is_dying():
			continue
		if unit.unit_owner == null or unit.unit_owner.team != team:
			continue
		var vision_range: float = unit.stats.vision_range
		if unit.position.distance_squared_to(target.position) <= vision_range * vision_range:
			is_visible = true
			break
	per_team[team] = [is_visible, now]
	return is_visible
