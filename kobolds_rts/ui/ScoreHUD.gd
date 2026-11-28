extends Node

@onready var score_label = $ScoreLabel
@onready var combo_label = $ComboLabel
@onready var combo_hud_timer = $ComboHUDTimer
@onready var combo_bar = $ComboBar
@onready var score_background = $ScoreBackground
@onready var combo_background = $ComboBackground
@onready var combo_bonus_label = $ComboLabel/ComboBonusLabel

var actual_score = 0
var display_score = 0
var combo_value = 0
var default_timer_duration = 10.0
# This is so we can't see the other player's scores.
var should_be_visible = true

func _process(_delta: float) -> void:
	if display_score < actual_score:
		if ((display_score + 2000) < actual_score):
			display_score += 100.0
		display_score = min(display_score + 10.0, actual_score)
		_update_display_score()
		
	# This is what slides the combo from the left of the screen to the right.
	if combo_label.position.x < 4.0:
		combo_label.position.x += 20.0
		
	if combo_background.position.x < 4.0:
		combo_background.position.x += 20.0
		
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
	combo_bonus_label.text = "+%d" % ScoreManager.calculate_combo_bonus(combo_value)
	_slide_combo_display()

func increment_combo():
	combo_value += 1
	combo_hud_timer.start(default_timer_duration)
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
	combo_label.position.x = -96.0
	combo_background.position.x = -96.0
	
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

func load_data(save_data: Dictionary):
	actual_score = save_data.score
	combo_value = save_data.combo
	if combo_value >= 2:
		# Note "should_be_visible" only gets sets for multiplayer games... which should be fine
		# as I don't think we will have save/load functionality for multiplayer.
		if should_be_visible:
			combo_label.visible = true
			combo_background.visible = true
			combo_bar.visible = true
	
	_set_timer_from_load(save_data.combo_time_left)
	_update_display_combo()

func resume_combo_hud_timer():
	combo_hud_timer.set_paused(false)

# Load the timer from a save file, but pause it so we have time to load everything else first.
func _set_timer_from_load(time_value):
	# Timer.start(0) doesn't mean "0 seconds left". It means "use wait_time" (10 s).
	# A save with no combo running stores 0, so leave the timer stopped.
	if time_value <= 0.0:
		combo_hud_timer.stop()
		return
	combo_hud_timer.set_paused(true)
	combo_hud_timer.start(time_value)

func show_combo_payout(bonus: int) -> void:
	if bonus <= 0 or not should_be_visible:
		return
	var popup := Label.new()
	popup.label_settings = score_label.label_settings
	popup.text = "+%d" % bonus
	popup.position = score_label.position + Vector2(score_label.size.x + 4.0, 0.0)
	add_child(popup)

	var tween := create_tween()
	tween.tween_property(popup, "position:y", popup.position.y - 8.0, 1.0)
	tween.parallel().tween_property(popup, "modulate:a", 0.0, 1.0)
	tween.tween_callback(popup.queue_free)

# The host's total. display_score counts up toward it in _process(); if a correction
# ever moves the total down, drop the display with it instead of leaving it too high.
func set_actual_score(value: int) -> void:
	actual_score = value
	display_score = min(display_score, actual_score)
