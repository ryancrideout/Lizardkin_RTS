shader_type canvas_item;

uniform vec4 base_color : source_color = vec4(1.0, 0.0, 1.0, 1.0);
uniform vec4 shadow_color : source_color = vec4(0.7, 0.0, 0.7, 1.0);
uniform vec4 pulse_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float pulses_per_second = 0.75;

void fragment() {
	// 0 -> 1 -> 0. Never fully white, so it can't be mistaken for the white player.
	float pulse = 0.6 * (0.5 - 0.5 * cos(TIME * TAU * pulses_per_second));
	vec4 current_color = texture(TEXTURE, UV);
	if (current_color == vec4(100.0/255.0, 100.0/255.0, 100.0/255.0, 1.0)) {
		COLOR = mix(base_color, pulse_color, pulse);
	}
	if (current_color == vec4(90.0/255.0, 75.0/255.0, 75.0/255.0, 1.0)) {
		COLOR = mix(shadow_color, pulse_color, pulse);
	}
}