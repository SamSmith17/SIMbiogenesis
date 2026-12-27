shader_type spatial;
render_mode unshaded, fog_disabled;

// A place pin on the globe: a small bead in its own colour with a dark edge
// and a lighter middle, so pins that stand close together stay apart to the
// eye and a pin reads on snow and on sand alike. No light: the same by day
// and at night.
uniform vec3 color : source_color = vec3(1.0, 0.75, 0.2);

void fragment() {
	float face = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float edge = 1.0 - smoothstep(0.30, 0.52, face);
	vec3 c = color * mix(0.86, 1.12, smoothstep(0.5, 1.0, face));
	ALBEDO = mix(c, color * 0.10, edge * 0.85);
}
