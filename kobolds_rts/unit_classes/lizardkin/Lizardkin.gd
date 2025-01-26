extends Unit

#func _ready():
	#if unit_color == "light_blue":
		#material = load("res://materials/light_blue_material.tres")
	#if unit_color == "orange":
		#material = load("res://materials/orange_material.tres")
	## Failsafe to ensure that unit doesn't automatically go to [0, 0]
	#movement_target = position
