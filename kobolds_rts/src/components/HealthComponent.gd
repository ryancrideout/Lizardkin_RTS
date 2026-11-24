extends ProgressBar

class_name HealthComponent

# Border for units with no owning Player (e.g. the enemy units on the single-player
# test maps, which have player_id 1 but no Player node). 
const NEUTRAL_BORDER_COLOR := Color(0.35, 0.35, 0.35, 1.0)

@onready var border: Panel = $Border

func _ready() -> void:
	set_border_color(NEUTRAL_BORDER_COLOR)

# Builds a fresh StyleBoxFlat each time. Never edit a shared one: every unit would change.
func set_border_color(color: Color) -> void:
	var style := StyleBoxFlat.new()
	style.draw_center = false        # border only; the black background comes from the ProgressBar
	style.set_border_width_all(1)
	style.set_expand_margin_all(1)   # draw the border just outside the bar, never over the fill
	style.border_color = color
	border.add_theme_stylebox_override("panel", style)

func initialize_healthbar(health_value):
	value = health_value
	max_value = health_value

@rpc("authority", "call_local", "reliable")
func receive_damage(damage_value):
	value -= damage_value
