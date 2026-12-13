shader_type spatial;
render_mode cull_back;

// F-054 slice 12a: the mushroom bed's picture. A low box (MushroomBed.mesh)
// whose UV.y runs 0 at the base to 1 at the rim. `fill` (0..1) raises the
// substrate line. The flush itself is slice 12b. Nothing else moves.
uniform float fill : hint_range(0.0, 1.0) = 0.0;
uniform vec4 shell_color : source_color = vec4(0.72, 0.55, 0.32, 1.0);
uniform vec4 substrate_color : source_color = vec4(0.86, 0.70, 0.36, 1.0);
uniform vec4 full_color : source_color = vec4(0.62, 0.46, 0.20, 1.0);

varying float height01;

void vertex() {
	height01 = UV.y;
}

void fragment() {
	// The eye meets the lid. A side-only fill line leaves that lid the shell colour.
	float up_face = smoothstep(0.65, 0.95, NORMAL.y);
	float line = step(height01, fill);
	float show = max(line, up_face * step(0.04, fill));
	vec3 substrate = mix(substrate_color.rgb, full_color.rgb, fill);
	ALBEDO = mix(shell_color.rgb, substrate, show);
	EMISSION = substrate * show * 0.18;
	ROUGHNESS = mix(0.65, 0.92, show);
}
