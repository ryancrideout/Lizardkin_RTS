extends Control

@onready var combo_timer = $ComboTimer

var score = 0
var combo = 0
var team = 0

func set_team(team_id):
	team = team_id

# Whenever a unit dies, we add the bounty.
func add_bounty(bounty):
	score += bounty
	combo += 1
	_restart_combo_timer()

func _restart_combo_timer():
	combo_timer.start()

func _on_ComboTimer_timeout() -> void:
	combo = 0
	# _apply_combo_multiplier
	GameManager.reset_combo_timer_for_players(team)
