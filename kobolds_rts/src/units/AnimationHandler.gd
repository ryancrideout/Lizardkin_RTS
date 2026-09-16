extends Node

class_name AnimationHandler

# I don't think this should live here, as right now it's used for animations but it could EASILY be used
# somewhere else.
func determine_direction(origin: Vector2, target: Vector2):
	"""
	This absolutely needs to live in a component, or a helper script (maybe it's a global?) so it
	can be accessed by other methods. I think having this as a compenent would be helpful, because
	then I think it's easier to partition the logic.
	
	I think we return degrees, because then based on the degree range then we can decide to flip the
	sprite.
	"""
	"""
	Degree Legend
			-90
		-135	-45
	-180			0
	180				0
		135		45
			90
	"""
	
	# In theory, we could remove some of these calculations if we wanted to optimize them.
	# For now though, I'm sticking with degrees as they're the easiest to work with.
	var direction_vector = origin.direction_to(target)
	var angle_in_radians = direction_vector.angle()
	var angle_in_degrees = rad_to_deg(angle_in_radians)
	
	return angle_in_degrees

func get_animation_name(direction_degree: float, verb: String) -> String:
	# Remember, the horizonal flipping of the sprite gets handled for us.
	if direction_degree <= 22.5 and direction_degree >= -22.5:
		return "%s_E" % verb
	elif direction_degree <= 67.5 and direction_degree >= 22.5:
		return "%s_SE" % verb
	elif direction_degree <= 112.5 and direction_degree >= 67.5:
		return "%s_S" % verb
	elif direction_degree <= 157.5 and direction_degree >= 112.5:
		return "%s_SE" % verb
	elif direction_degree <= 180.0 and direction_degree >= 157.5:
		return "%s_E" % verb
	elif direction_degree >= -67.5 and direction_degree <= -22.5:
		return "%s_NE" % verb
	elif direction_degree >= -112.5 and direction_degree <= -67.5:
		return "%s_N" % verb
	elif direction_degree >= -157.5 and direction_degree <= -112.5:
		return "%s_NE" % verb
	elif direction_degree >= -180.0 and direction_degree <= -157.5:
		return "%s_E" % verb
	return ""

func play_directional_animation(direction_degree: float, animation_player: AnimationPlayer, verb: String):
	animation_player.play(get_animation_name(direction_degree, verb))
