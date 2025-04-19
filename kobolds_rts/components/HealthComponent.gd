extends ProgressBar
class_name HealthComponent

@export var maximum_health := 65.0
var current_health : float

func _ready():
	# Technically we could just have the "value" be current health,
	# But I think having both will make more intuitive sense.
	current_health = maximum_health
	value = maximum_health
	max_value = maximum_health

@rpc("any_peer", "call_local", "reliable")
func receive_damage(damage_value):
	current_health -= damage_value
	value = current_health
