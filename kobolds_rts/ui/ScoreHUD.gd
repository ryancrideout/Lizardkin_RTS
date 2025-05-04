extends Node

@onready var score_label = $ScoreLabel
@onready var combo_label = $ComboLabel
@onready var combo_hud_timer = $ComboHUDTimer
@onready var combo_bar = $ComboBar
@onready var score_background = $ScoreBackground
@onready var combo_background = $ComboBackground

var actual_score = 0
var display_score = 0
var combo_value = 0
# This is so we can't see the other player's scores.
var should_be_visible = true

func _process(_delta: float) -> void:
	if display_score < actual_score:
		if ((display_score + 2000) < actual_score):
			display_score += 100.0
		display_score += 10.0
		_update_display_score()
		
	# This is what slides the combo from the right of the screen to the left.
	if combo_label.position.x > 370.0:
		combo_label.position.x -= 20.0
		
	if combo_background.position.x > 369.0:
		combo_background.position.x -= 20.0
		
	if combo_bar.value >= combo_hud_timer.get_time_left():
		combo_bar.value = combo_hud_timer.get_time_left()
	elif combo_bar.value < combo_hud_timer.get_time_left():
		combo_bar.value = (combo_bar.value + combo_hud_timer.get_time_left()) / 2.0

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
	_slide_combo_display()

func increment_combo():
	combo_value += 1
	combo_hud_timer.start()
	if combo_value >= 2:
		if should_be_visible:
			combo_label.visible = true
			combo_background.visible = true
			combo_bar.visible = true
	_update_display_combo()

func reset_combo():
	combo_value = 0
	combo_label.visible = false
	combo_background.visible = false
	combo_bar.visible = false
	_update_display_combo()
	
# Technically this only sets the position of the combo timer, but this
# will facilitate it being moved in the future.
func _slide_combo_display():
	combo_label.position.x = 490.0
	combo_background.position.x = 489.0
	
func set_should_be_visible(boolean_value):
	should_be_visible = boolean_value
	if not should_be_visible:
		_hide_all_elements()
	
func _hide_all_elements():
	score_label.visible = false
	combo_label.visible = false
	combo_bar.visible = false
	score_background.visible = false
	combo_background.visible = false

# This should be redundant, but in case the HUD combo timer times out,
# reset the combo. This could lead to desync issues, so I may need to 
# remove this.
func _on_ComboHUDTimer_timeout() -> void:
	reset_combo()
