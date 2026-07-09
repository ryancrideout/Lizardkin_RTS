shader_type canvas_item;

uniform vec4 base_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 shadow_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

void fragment() {
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color == vec4(100.0/255.0, 100.0/255.0, 100.0/255.0, 1.0)) {
		COLOR = base_color;
	}
	if (current_color == vec4(90.0/255.0, 75.0/255.0, 75.0/255.0, 1.0)) {
		COLOR = shadow_color;
	}
}

//void light() {
//	// Called for every pixel for every light affecting the CanvasItem.
//	// Uncomment to replace the default light processing function with this one.
//}
