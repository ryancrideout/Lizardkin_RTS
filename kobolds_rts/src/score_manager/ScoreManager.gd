extends Node

class_name ScoreManager

@onready var combo_timer = $ComboTimer
# Bonus for REACHING each combo count, for counts 2..9. Nothing for a combo of 1.
const EARLY_COMBO_BONUSES := [20, 50, 100, 200, 250, 300, 350, 400]

var score = 0
var combo = 0
var kills = 0
var team = 0
var default_timer_duration = 10.0

func set_team(team_id):
	team = team_id

func load_data(save_data: Dictionary):
	"""
	"score_data: {
	"combo_time_left": 0.0,
	"score": 0,
	"combo": 0,
	"kills": 0,
	"team": 0,
	}
	"""
	score = save_data.score
	combo = save_data.combo
	kills = save_data.kills
	team = save_data.team
	_set_timer_from_load(save_data.combo_time_left)

# Whenever a unit dies, we add the bounty.
func add_bounty(bounty):
	score += bounty
	combo += 1
	kills += 1
	_restart_combo_timer()

func _restart_combo_timer():
	combo_timer.start(default_timer_duration)
	
func resume_combo_timer():
	combo_timer.set_paused(false)

# Load the timer from a save file, but pause it so we have time to load everything else first.
func _set_timer_from_load(time_value):
	# Timer.start(0) doesn't mean "0 seconds left". It means "use wait_time" (10 s).
	# A save with no combo running stores 0, so leave the timer stopped.
	if time_value <= 0.0:
		combo_timer.stop()
		return
	combo_timer.set_paused(true)
	combo_timer.start(time_value)

func _on_ComboTimer_timeout() -> void:
	# Only the host decides when a combo pays out, the same way it decides deaths.
	# In single player, is_server() is true (OfflineMultiplayerPeer), so this always runs.
	if not multiplayer.is_server():
		return
	var combo_bonus := calculate_combo_bonus(combo)
	GameManager.sync_combo_payout.rpc(team, combo_bonus, score + combo_bonus)

# Takes the host's total instead of adding the bonus, so a drifted client snaps back.
func apply_combo_payout(new_score: int) -> void:
	score = new_score
	combo = 0
	combo_timer.stop()
	
# The bonus added for reaching combo count `step`.
static func bonus_for_combo_step(step: int) -> int:
	if step < 2:
		return 0
	if step <= 9:
		return EARLY_COMBO_BONUSES[step - 2]
	if step < 20:
		return 500
	if step < 30:
		return 600
	if step < 40:
		return 700
	if step < 50:
		return 850
	if step < 60:
		return 1000
	if step < 70:
		return 1150
	if step < 80:
		return 1300
	return 1500

# Total bonus paid out for a combo of `combo_count` kills. A 5-combo pays 370.
static func calculate_combo_bonus(combo_count: int) -> int:
	var total := 0
	for step in range(2, combo_count + 1):
		total += bonus_for_combo_step(step)
	return total

func get_combo_time_left():
	return combo_timer.time_left
