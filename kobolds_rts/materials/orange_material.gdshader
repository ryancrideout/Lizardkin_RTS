shader_type canvas_item;

void vertex() {
	// Called for every vertex the material is visible on.
}

void fragment() {
	// Called for every pixel the material is visible on.
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color == vec4(100.0/255.0, 100.0/255.0, 100.0/255.0, 1)) {
		COLOR = vec4(223.0/255.0, 113.0/255.0, 38.0/255.0, 1);
	}
	if (current_color == vec4(90.0/255.0, 75.0/255.0, 75.0/255.0, 1)) {
		COLOR = vec4(198.0/255.0, 103.0/255.0, 28.0/255.0, 1);
	}
}

//void light() {
	// Called for every pixel for every light affecting the CanvasItem.
	// Uncomment to replace the default light processing function with this one.
//}
