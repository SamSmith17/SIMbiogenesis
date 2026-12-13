shader_type spatial;
render_mode cull_back;

// F-054 slice 11: the insect bin's picture. A plain box (InsectBin.mesh) whose
// UV.y runs 0 at the base to 1 at the rim. `fill` (0..1) raises the substrate
// line up the walls and warms its tint as the bin fills. Nothing else moves.
uniform float fill : hint_range(0.0, 1.0) = 0.0;
uniform vec4 shell_color : source_color = vec4(0.30, 0.31, 0.33, 1.0);
uniform vec4 substrate_color : source_color = vec4(0.36, 0.26, 0.14, 1.0);
uniform vec4 full_color : source_color = vec4(0.52, 0.34, 0.16, 1.0);

varying float height01;

void vertex() {
	height01 = UV.y;
}

void fragment() {
	float inside = step(height01, fill);
	vec3 substrate = mix(substrate_color.rgb, full_color.rgb, fill);
	ALBEDO = mix(shell_color.rgb, substrate, inside);
	ROUGHNESS = mix(0.6, 0.95, inside);
}
