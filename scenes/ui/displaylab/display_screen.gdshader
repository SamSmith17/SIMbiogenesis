shader_type spatial;
render_mode cull_back;

// F-032 Display Lab: the lit face of a placed screen (DisplayBuilder's
// "Screen" quad). Dark glass that EMITS its picture: `energy` is
// DisplayPhoto.screen_energy x the time-of-day exposure (0 = switched off, a
// plain dark glossy panel), so a bright panel crosses Main's glow threshold
// and blooms. One ShaderMaterial per display (no instance uniforms: every
// object using one reserves slots of the global buffer).

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float energy = 0.0;
uniform vec3 tint : source_color = vec3(1.0, 1.0, 1.0);
// How much the picture dims seen from the side (an LCD's viewing angle).
uniform float off_axis : hint_range(0.0, 1.0) = 0.35;

void fragment() {
	vec3 px = texture(tex, UV).rgb * tint;
	ALBEDO = vec3(0.012);
	ROUGHNESS = 0.18;
	SPECULAR = 0.5;
	METALLIC = 0.0;
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	// The base of every pow() is clamped (a negative base is NaN, and the glow
	// pass turns one NaN pixel into a bright square).
	float side = pow(max(facing, 0.0001), 0.6);
	float dim = mix(1.0, side, clamp(off_axis, 0.0, 1.0));
	EMISSION = px * max(energy, 0.0) * dim;
}
