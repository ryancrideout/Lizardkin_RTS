extends Node

@onready var combo_timer = $ComboTimer

var score = 0
var combo = 0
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
	"team": 0,
	}
	"""
	score = save_data.score
	combo = save_data.combo
	team = save_data.team
	_set_timer_from_load(save_data.combo_time_left)

# Whenever a unit dies, we add the bounty.
func add_bounty(bounty):
	score += bounty
	combo += 1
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
	var combo_bonus = _calculate_combo_bonus()
	GameManager.add_score_bounty_for_players(team, combo_bonus)
	combo = 0
	GameManager.reset_combo_timer_for_players(team)
	
func _calculate_combo_bonus():
	"""
	Combo Bonus additions per unit killed - this could be subject to change.
	2 - 20
	3 - 50
	4 - 100
	5 - 200
	6 - 250
	7 - 300
	8 - 350
	9 - 400
	10-19 - 500
	20-29 - 600
	30-39 - 700
	40-49 - 850
	50+ - 1000
	"""
	var combo_bonus = 0
	# Remember, we don't get anything for combos of 1.
	var combo_index = 2
	while combo_index <= combo:
		if combo_index == 2:
			combo_bonus += 20
		elif combo_index == 3:
			combo_bonus += 50
		elif combo_index == 4:
			combo_bonus += 100
		elif combo_index == 5:
			combo_bonus += 200
		elif combo_index == 6:
			combo_bonus += 250
		elif combo_index == 7:
			combo_bonus += 300
		elif combo_index == 8:
			combo_bonus += 350
		elif combo_index == 9:
			combo_bonus += 400
		elif 10 <= combo_index and combo_index < 20:
			combo_bonus += 500
		elif 20 <= combo_index and combo_index < 30:
			combo_bonus += 600
		elif 30 <= combo_index and combo_index < 40:
			combo_bonus += 700
		elif 40 <= combo_index and combo_index < 50:
			combo_bonus += 850
		elif 50 <= combo_index:
			combo_bonus += 1000
			
		combo_index += 1
		
	return combo_bonus

func get_combo_time_left():
	return combo_timer.time_left
