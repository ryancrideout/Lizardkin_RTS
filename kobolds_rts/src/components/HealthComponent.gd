extends ProgressBar

class_name HealthComponent

#func _ready():
	#value = maximum_health
	#max_value = maximum_health
	
func initialize_healthbar(health_value):
	value = health_value
	max_value = health_value

@rpc("any_peer", "call_local", "reliable")
func receive_damage(damage_value):
	value -= damage_value
