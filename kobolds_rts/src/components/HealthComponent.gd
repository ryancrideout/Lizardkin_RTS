extends ProgressBar

class_name HealthComponent

func initialize_healthbar(health_value):
	value = health_value
	max_value = health_value

@rpc("authority", "call_local", "reliable")
func receive_damage(damage_value):
	value -= damage_value
