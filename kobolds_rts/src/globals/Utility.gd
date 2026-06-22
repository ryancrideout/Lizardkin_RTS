extends Node

func flock_movement(units, position_modifier):
	# TODO: We may need to sort this based on unit size.
	# Caution! This assumes all unit collision boxes are circles.
	var unit_radius = 0
	for unit in units:
		# This might techincally break if all of the units die during selection.
		if is_instance_valid(unit):
			unit_radius = unit.collision_shape.shape.get_radius()
			break

	var movement_target_offset = unit_radius * 2
	# This will have to increase as we add more units.
	var depth_layer = 1
			
	# First unit will always have original coordinates
	position_modifier.append(Vector2.ZERO)
			
	# Start working on the next units in the set.
	var x_offset = 1
	var y_offset = 0
	for unit in units:
		# First we add the new position offset
		var position_offset = Vector2.ZERO
		position_offset.x += (x_offset * movement_target_offset)
		position_offset.y += (y_offset * movement_target_offset)
		position_modifier.append(position_offset)
		# Then we do the logic to determine the next offset.
				
		# NOTE: If the y_offset is less than the depth layer,
		#       Then we only need to do the X values on the edges.
		#       If the y_offset is equal to the depth layer, then
		#       we need to do the entire top and bottom row.
				
		if abs(y_offset) < depth_layer:
			# If positive, then always do negative next.
			if x_offset > 0:
				x_offset *= -1
			elif x_offset < 0:
				# Make the x_offset positive again.
				x_offset *= -1
				# Move up or down a y-layer as appropriate. 
				if y_offset == 0:
					y_offset += 1
					# Check to see if we go to the top layer next
					if y_offset == depth_layer:
						x_offset = 0
				elif y_offset > 0:
					y_offset *= -1
				elif y_offset < 0:
					y_offset *= -1
					y_offset += 1
					# If we're going to the top layer next, set
					# x_offset to be zero to help with future logic.
					if y_offset == depth_layer:
						x_offset = 0
		# Now we work on the top/bottom layer.
		elif abs(y_offset) == depth_layer:
			# Check to see if we're putting in the cordinate at the last position.
			if x_offset != (-1 * depth_layer):
				if x_offset == 0:
					x_offset += 1
				elif x_offset > 0:
					x_offset *= -1
				elif x_offset < 0:
					x_offset *= -1
					x_offset += 1
			elif x_offset == (-1 * depth_layer):
				# If we're at the top layer, go to the bottom layer
				if y_offset > 0:
					x_offset = 0
					y_offset *= -1
				elif y_offset < 0:
					# Increase the depth layer
					depth_layer += 1
					y_offset = 0
					x_offset = depth_layer
					
	return position_modifier
