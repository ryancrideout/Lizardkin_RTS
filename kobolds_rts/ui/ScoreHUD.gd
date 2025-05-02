extends Node

@onready var score_label = $ScoreLabel
@onready var combo_label = $ComboLabel
@onready var combo_hud_timer = $ComboHUDTimer

var actual_score = 0
var display_score = 0
var combo_value = 0

func _process(_delta: float) -> void:
	if display_score < actual_score:
		display_score += 20.0
		_update_display_score()

func add_bounty_to_actual_score(bounty_value):
	actual_score += bounty_value

func _update_display_score():
	var string_score = str(int(display_score))
	while string_score.length() < 8:
		string_score = "0" + string_score
	score_label.text = string_score

func _update_display_combo():
	var string_combo = str(int(combo_value))
	while string_combo.length() < 4:
		string_combo = "0" + string_combo
	combo_label.text = string_combo + " Combo"

func increment_combo():
	combo_value += 1
	if combo_value >= 2:
		combo_label.visible = true
	_update_display_combo()

func reset_combo():
	combo_value = 0
	combo_label.visible = false
	_update_display_combo()
	
func _slide_combo_display():
	pass
