extends Node

class_name MatchController

# Host checks the rules and tells everyone. Same pattern as deaths.
# Rules by team count (step4_code_rules.md Part 0):
#   2+ teams (Head-to-Head), by the lobby's win condition:
#     ANNIHILATION: last team standing wins. At time up, or if everyone dies at once,
#       the highest score wins.
#     SCORE: the highest score wins. The match still ends as soon as one team (or none)
#       has units left, and that team can still win on score.
#   1 team (Co-Op, Archon, and single player on a score-attack map):
#     lose every unit: defeat. Time up: the score is the result.
#     With no kill target, clearing the neutrals is a victory (the test maps).
#   1 player on any other map: free play. Only the timer ends it.
# Any mode: reaching the map's neutral kill target ends the match.
signal match_ended(reason: int, winning_team: int, final_scores: Dictionary)
signal neutral_kills_changed(kills: int)

# New reasons go at the end: the end screen and the tests use the numbers.
enum EndReason { LAST_TEAM_STANDING, NEUTRALS_CLEARED, PLAYERS_ELIMINATED, TIME_UP,
	KILL_TARGET_REACHED, TEAM_WIPED_OUT }
enum WinCondition { ANNIHILATION, SCORE }

const CHECK_INTERVAL := 1.0
const NO_WINNER := -1

var time_limit_sec := 0
var kill_target := 0
var win_condition: int = WinCondition.ANNIHILATION
var score_attack := false
# Every peer counts down for the HUD. Only the host's reaching zero ends the match.
var time_left := 0.0
# Every peer counts, for the HUD. Only the host's count ends the match.
var neutral_kills := 0
# Lobby size at the start. GameManager.Players loses anyone who disconnects.
var players_at_start := 0
var _check_time := 0.0
var _ended := false
var _had_neutrals := false
var _free_play := false

# BaseMap calls this and set_rules() before add_child.
func setup(limit_sec: int) -> void:
	time_limit_sec = limit_sec
	time_left = float(limit_sec)

func set_rules(neutral_kill_target: int, condition: int, is_score_attack: bool) -> void:
	kill_target = neutral_kill_target
	win_condition = condition
	score_attack = is_score_attack

func _ready() -> void:
	# BaseMap adds this after every scene and start-location unit exists.
	_had_neutrals = _neutrals_left() > 0
	players_at_start = GameManager.Players.size()
	# Counted at the start, so a Co-Op partner leaving doesn't turn the match into free play.
	_free_play = is_free_play(players_at_start, score_attack)
	for unit in get_tree().get_nodes_in_group("Unit"):
		_watch_unit(unit)
	# Units spawned later arrive through this. BaseMap adds the MapSpawner first.
	get_parent().get_node("MapSpawner").units_spawned.connect(_on_units_spawned)

static func is_free_play(player_count: int, is_score_attack: bool) -> bool:
	return player_count == 1 and not is_score_attack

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
	var alive := _teams_alive()
	if is_pvp():
		if alive.size() > 1:
			return
		if win_condition == WinCondition.SCORE:
			_finish_on_score(EndReason.TEAM_WIPED_OUT)
		elif alive.size() == 1:
			_finish(EndReason.LAST_TEAM_STANDING, alive.keys()[0])
		else:
			# Everyone died in the same second. The highest score breaks the tie.
			_finish_on_score(EndReason.PLAYERS_ELIMINATED)
	else:
		# Neutrals first: if the last neutral and the last player unit die in the
		# same second, the players did the job.
		if kill_target == 0 and _had_neutrals and _neutrals_left() == 0:
			_finish(EndReason.NEUTRALS_CLEARED, GameManager.Teams.keys()[0])
		elif alive.is_empty():
			_finish(EndReason.PLAYERS_ELIMINATED, NO_WINNER)

func _end_on_time_up() -> void:
	if _ended:   # _physics_process already stops after the end; this covers direct calls
		return
	if is_pvp():
		_finish_on_score(EndReason.TIME_UP)
	else:
		_send_end(EndReason.TIME_UP, NO_WINNER, _final_scores())

func _end_on_kill_target() -> void:
	if _ended:
		return
	if is_pvp():
		_finish_on_score(EndReason.KILL_TARGET_REACHED)
	else:
		_finish(EndReason.KILL_TARGET_REACHED, GameManager.Teams.keys()[0])

func _finish(reason: int, winning_team: int) -> void:
	_send_end(reason, winning_team, _final_scores())

# Highest score wins; NO_WINNER (a draw) on a tie for first.
func _finish_on_score(reason: int) -> void:
	var scores := _final_scores()
	_send_end(reason, _highest_scoring_team(scores), scores)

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

# --- Kill count ----------------------------------------------------------------

func _on_units_spawned(units: Array) -> void:
	for unit in units:
		_watch_unit(unit)

func _watch_unit(unit) -> void:
	unit.state_machine.unit_died.connect(_on_unit_died)

# Deaths reach every peer (set_dying_state is an RPC), so every peer counts for its HUD.
# Checked at death, not at spawn: a rescued unit has an owner by then and doesn't count.
func _on_unit_died(unit) -> void:
	if unit.unit_owner != null or unit.rescuable:
		return
	neutral_kills += 1
	neutral_kills_changed.emit(neutral_kills)
	if multiplayer.is_server() and kill_target > 0 and neutral_kills >= kill_target:
		_end_on_kill_target()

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
# A rescuable unit is waiting for a player, not fighting one.
func _neutrals_left() -> int:
	var count := 0
	for unit in get_tree().get_nodes_in_group("Unit"):
		if _is_living(unit) and unit.unit_owner == null and not unit.rescuable:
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
