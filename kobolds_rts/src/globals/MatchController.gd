extends Node

# Host checks the win condition and tells everyone. Same pattern as deaths.
signal match_ended(winning_team: int)

const CHECK_INTERVAL := 1.0
var _time := 0.0
var _ended := false

func _physics_process(delta: float) -> void:
	if _ended or not multiplayer.is_server():
		return
	_time += delta
	if _time < CHECK_INTERVAL:
		return
	_time = 0.0
	var winner := _winning_team()
	if winner != -1:
		end_match.rpc(winner)

# Default rule: last team with living units wins. -1 = keep playing.
func _winning_team() -> int:
	var teams_alive := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if is_instance_valid(unit) and not unit.is_dying() and unit.unit_owner != null:
			teams_alive[unit.unit_owner.team] = true
	if teams_alive.size() == 1:
		return teams_alive.keys()[0]
	return -1

@rpc("authority", "call_local", "reliable")
func end_match(winning_team: int) -> void:
	_ended = true
	match_ended.emit(winning_team)
	# TODO: Victory/Defeat screen per local Player (compare winning_team to player.team),
	# with a "Back to menu" button that calls NetworkManager.leave() in multiplayer.
