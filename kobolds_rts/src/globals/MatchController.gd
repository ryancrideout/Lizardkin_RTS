extends Node

class_name MatchController

# Host checks the rules and tells everyone. Same pattern as deaths.
# Rules by team count (step3_match_end_code.md Part 2):
#   2+ teams: last team standing; at time up, highest score wins.
#   1 team, 2+ players (Co-Op, Archon): clear the neutrals or lose every unit;
#   at time up, the score is the result.
#   1 player (single player): free play. Only the timer ends it.
signal match_ended(reason: int, winning_team: int, final_scores: Dictionary)

enum EndReason { LAST_TEAM_STANDING, NEUTRALS_CLEARED, PLAYERS_ELIMINATED, TIME_UP }

const CHECK_INTERVAL := 1.0
const NO_WINNER := -1

var time_limit_sec := 0
# Every peer counts down for the HUD. Only the host's reaching zero ends the match.
var time_left := 0.0
var _check_time := 0.0
var _ended := false
var _had_neutrals := false
var _free_play := false

# BaseMap calls this before add_child.
func setup(limit_sec: int) -> void:
	time_limit_sec = limit_sec
	time_left = float(limit_sec)

func _ready() -> void:
	# BaseMap adds this after every scene and start-location unit exists.
	_had_neutrals = _neutrals_left() > 0
	# Counted at the start, so a Co-Op partner leaving doesn't turn the match into free play.
	_free_play = GameManager.Players.size() == 1

func has_time_limit() -> bool:
	return time_limit_sec > 0

func is_pvp() -> bool:
	return GameManager.Teams.size() >= 2

# BaseMap keeps the tree paused until every peer has loaded (begin_match), and this node
# pauses with it. So the countdown starts at begin_match on every peer without any extra
# code, and stops when the single player pause menu pauses the tree.
func _physics_process(delta: float) -> void:
	if _ended:
		return
	if has_time_limit():
		time_left = maxf(time_left - delta, 0.0)
	if not multiplayer.is_server():
		return
	if has_time_limit() and time_left <= 0.0:
		_end_on_time_up()
		return
	_check_time += delta
	if _check_time < CHECK_INTERVAL:
		return
	_check_time = 0.0
	_check_rules()

func _check_rules() -> void:
	if _ended or _free_play:
		return
	if is_pvp():
		var alive := _teams_alive()
		if alive.size() == 1:
			_finish(EndReason.LAST_TEAM_STANDING, alive.keys()[0])
		elif alive.is_empty():
			# Everyone died in the same second. The end screen shows a draw.
			_finish(EndReason.PLAYERS_ELIMINATED, NO_WINNER)
	else:
		# Neutrals first: if the last neutral and the last player unit die in the
		# same second, the players did the job.
		if _had_neutrals and _neutrals_left() == 0:
			_finish(EndReason.NEUTRALS_CLEARED, GameManager.Teams.keys()[0])
		elif _teams_alive().is_empty():
			_finish(EndReason.PLAYERS_ELIMINATED, NO_WINNER)

func _end_on_time_up() -> void:
	if _ended:   # _physics_process already stops after the end; this covers direct calls
		return
	var scores := _final_scores()
	var winner := NO_WINNER
	if is_pvp():
		winner = _highest_scoring_team(scores)
	_send_end(EndReason.TIME_UP, winner, scores)

func _finish(reason: int, winning_team: int) -> void:
	_send_end(reason, winning_team, _final_scores())

func _send_end(reason: int, winning_team: int, scores: Dictionary) -> void:
	# Stop the host checking again before its own end_match arrives.
	_ended = true
	end_match.rpc(reason, winning_team, scores)

@rpc("authority", "call_local", "reliable")
func end_match(reason: int, winning_team: int, final_scores: Dictionary) -> void:
	_ended = true
	# Pay out every running combo and stop the combo timers, so nothing changes the
	# score after this. sync_combo_payout is an RPC, but here it's called as a plain
	# function: end_match already runs on every peer.
	for team_id in final_scores:
		if not GameManager.Teams.has(team_id):
			continue
		var score_manager = GameManager.Teams[team_id].score_manager
		var bonus: int = final_scores[team_id] - score_manager.score
		GameManager.sync_combo_payout(team_id, bonus, final_scores[team_id])
	match_ended.emit(reason, winning_team, final_scores)

# --- Rules helpers -------------------------------------------------------------

# Team id -> true, for teams with a living owned unit and a connected player.
func _teams_alive() -> Dictionary:
	var alive := {}
	for unit in get_tree().get_nodes_in_group("Unit"):
		if not _is_living(unit) or unit.unit_owner == null:
			continue
		var team = unit.unit_owner.team
		if not alive.has(team) and _team_has_connected_player(team):
			alive[team] = true
	return alive

# Ownerless units are neutrals: Bounty's neutrals and the test maps' enemy armies.
func _neutrals_left() -> int:
	var count := 0
	for unit in get_tree().get_nodes_in_group("Unit"):
		if _is_living(unit) and unit.unit_owner == null:
			count += 1
	return count

func _is_living(unit) -> bool:
	return is_instance_valid(unit) and not unit.is_dying()

# A disconnected player's units stay on the map (multiplayer_sync.md 1.4), so living
# units alone don't keep a team in the match. Offline, everyone counts as connected.
func _team_has_connected_player(team: int) -> bool:
	if not NetworkManager.is_online():
		return true
	var connected := multiplayer.get_peers()
	connected.append(multiplayer.get_unique_id())
	for player in GameManager.Teams[team].players:
		if is_instance_valid(player) and connected.has(player.network_id):
			return true
	return false

# Score includes any combo still running: the match is over, so it pays out now.
func _final_scores() -> Dictionary:
	var scores := {}
	for team_id in GameManager.Teams:
		var score_manager = GameManager.Teams[team_id].score_manager
		scores[team_id] = score_manager.score + ScoreManager.calculate_combo_bonus(score_manager.combo)
	return scores

# NO_WINNER on a tie for first.
func _highest_scoring_team(scores: Dictionary) -> int:
	var best_team := NO_WINNER
	var best_score := -1
	var tied := false
	for team_id in scores:
		if scores[team_id] > best_score:
			best_score = scores[team_id]
			best_team = team_id
			tied = false
		elif scores[team_id] == best_score:
			tied = true
	return NO_WINNER if tied else best_team
