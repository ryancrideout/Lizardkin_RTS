extends Node

@export var ScoreManagerScene = preload("res://src/score_manager/ScoreManager.tscn")

var Players = {}

# Width and Height are in pixels
var map_width
var map_height

## Team manager
var Teams = {}

# Menu related variables
const SINGLE_PLAYER = "single_player"
const MULTI_PLAYER = "multi_player"
# Default to Single Player unless otherwise specified.
var game_type = SINGLE_PLAYER

func instantiate_teams():
	Teams[Teams.size()] = {
		"players": [],
		"score_manager": _instantiate_score_manager()
	}

func _instantiate_score_manager():
	return ScoreManagerScene.instantiate()

func set_game_type(string):
	match string:
		SINGLE_PLAYER:
			game_type = SINGLE_PLAYER
		MULTI_PLAYER:
			game_type = MULTI_PLAYER

func get_game_type() -> String:
	return game_type

func receive_score_bounty(team_id, score_bounty):
	Teams[team_id].score_manager.add_bounty(score_bounty)
	# Need to update the player's HUD display as well.
	var players = Teams[team_id].players
	for player in players:
		player.score_hud.add_bounty_to_actual_score(score_bounty)
	# print(score_bounty) # This works... but this gets called a LOT.
	# print(team_id)
