extends Node

@onready var score_title_label = $ScoreTitle
@onready var score_value_label = $ScoreValue

var actual_score = 0
var display_score = 0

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
	score_value_label.text = string_score
